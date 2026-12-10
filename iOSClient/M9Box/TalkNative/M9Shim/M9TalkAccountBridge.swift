import Foundation
import UIKit
import SDWebImage

/// M9: one-way bridge from the host app account to the Talk account (design 03/12, section 3).
/// The Talk has no login of its own: it uses server, login name and app password already stored by the app
/// (`NCSession` + `NCPreferences`, same sources as `M9BoxSyncCredentials`).
enum M9TalkAccountBridge {

    /// `NCSession` account string of the host app, used for the NextcloudKit calls ported to 7.x.
    private(set) static var hostAccount: String = ""

    /// The Talk shares `URLCache.shared` and `SDImageCache.shared` (avatars, previews, link previews) between accounts, and
    /// the keys are URLs: on the same server a path can answer differently per user. Cleared when the account changes
    /// (and on removal), as the Android app does. A seam for the tests.
    nonisolated(unsafe) static var clearSharedCaches: () -> Void = {
        URLCache.shared.removeAllCachedResponses()
        SDImageCache.shared.clearMemory()
        SDImageCache.shared.clearDisk(onCompletion: nil)
        NCAPIController.giphyImageCache.clearMemory()
        NCAPIController.giphyImageCache.clearDisk(onCompletion: nil)
    }

    /// The call push of account B must not take the Talk (and its pending uploads) from under an open chat of account A.
    static func isOtherAccountPresented(_ account: String, presented: Bool, hostAccount: String) -> Bool {
        presented && !hostAccount.isEmpty && hostAccount != account
    }

    /// After the host of an account was closed: the weak `presented` may outlive the dismissal for a moment.
    static func forgetHostAccount() { hostAccount = "" }

    /// Makes sure the Talk database has exactly the host account, active and with its credential.
    /// Returns nil when the host account has no usable credential.
    @discardableResult
    static func prepare(hostAccount: String) -> TalkAccount? {
        let session = NCSession.shared.getSession(account: hostAccount)
        let password = NCPreferences().getPassword(account: hostAccount)
        guard !session.urlBase.isEmpty, !session.user.isEmpty, !password.isEmpty else { return nil }

        self.hostAccount = hostAccount
        let database = NCDatabaseManager.sharedInstance()
        let server = session.urlBase.hasSuffix("/") ? String(session.urlBase.dropLast()) : session.urlBase
        let talkAccountId = database.accountId(forUser: session.user, inServer: server)

        // The app is the source of truth: the Talk never keeps an account the app does not have.
        let others = database.allAccounts().filter { $0.accountId != talkAccountId }
        if !others.isEmpty { clearSharedCaches() }
        for other in others {
            // switching account is not removing it: its delivered notifications and the app icon badge stay as they are
            removeTalkData(forAccountId: other.accountId, notifications: false)
        }

        if database.talkAccount(forAccountId: talkAccountId) == nil {
            database.createAccount(forUser: session.user, inServer: server)
        }
        if !session.userId.isEmpty {
            database.updateTalkAccount(forAccountId: talkAccountId) { $0.userId = session.userId }
        }
        NCKeyChainController.sharedInstance().setToken(password, forAccountId: talkAccountId)
        database.setActiveAccountWithAccountId(talkAccountId)
        return database.talkAccount(forAccountId: talkAccountId)
    }

    /// Account removed in the app (called by `NCAccount.deleteAccount`, before the app forgets the session): drops the
    /// Talk rows of that account, its credential and push keys, profile images, downloads and pending jobs.
    /// Other accounts keep everything. Works whether or not Conversas was ever opened.
    static func removeTalkData(forUser user: String, inServer urlBase: String) {
        let server = urlBase.hasSuffix("/") ? String(urlBase.dropLast()) : urlBase
        removeTalkData(forAccountId: NCDatabaseManager.sharedInstance().accountId(forUser: user, inServer: server))
        NCLog.removeAllLogfiles() // the log lines carry login, server and message data
    }

    static func removeTalkData(forAccountId accountId: String, notifications: Bool = true) {
        let database = NCDatabaseManager.sharedInstance()
        if let account = database.talkAccount(forAccountId: accountId) {
            NCSettingsController.sharedInstance().externalSignalingController(forAccountId: accountId)?.disconnect()
            NCAPIController.sharedInstance().removeProfileImage(forAccount: account)
            NCAPIController.sharedInstance().removeAPISessionManager(forAccount: account)
            ChatBackgroundUploader.shared.removeJobs(forAccountId: accountId)
            if notifications { NCNotificationController.sharedInstance().removeAllNotifications(forAccountId: accountId) }
            NCChatFileController(account: account).deleteDownloadDirectory()
            database.removeAccount(withAccountId: accountId)
        }
        clearSharedCaches()
        // only this account's items: the keychain is shared by every Talk account of the app
        NCKeyChainController.sharedInstance().removeItems(forAccountId: accountId)
    }

    /// The app switched account (e.g. tap on a Files or Calendar push of another account). An open Conversas belongs to
    /// the previous account: its chat is left and the host closed right away, before anything of the new account is
    /// prepared (`prepare` drops the previous account's Talk data, token included). The tap shows its own screen; the
    /// new account opens Conversas from the menu. Same account: closes only if it lost Conversas.
    @MainActor
    static func hostAccountDidChange(to account: String) {
        guard M9TalkNativeHost.presented != nil else { return }
        guard hostAccount == account else {
            forgetHostAccount()
            M9TalkNativeHost.close(animated: false)
            return
        }
        Task { @MainActor in
            if await !M9TalkPlanGate.shared.ensure(account: account) { M9TalkNativeHost.close() }
        }
    }

    /// Account removal (`NCAccount.deleteAccount`, also on 401 and remote wipe): an open Conversas of that account is
    /// closed (chat left) before its Talk data goes, so its messages never stay on screen after the account is gone.
    @MainActor
    static func closeHost(ofRemovedAccount account: String) async {
        guard M9TalkNativeHost.presented != nil, hostAccount == account else { return }
        await withCheckedContinuation { done in M9TalkNativeHost.close(animated: false) { done.resume() } }
        forgetHostAccount()
    }
}
