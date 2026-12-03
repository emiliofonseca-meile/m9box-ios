import Foundation
import UIKit

/// M9: one-way bridge from the host app account to the Talk account (design 03/12, section 3).
/// The Talk has no login of its own: it uses server, login name and app password already stored by the app
/// (`NCSession` + `NCPreferences`, same sources as `M9BoxSyncCredentials`).
enum M9TalkAccountBridge {

    /// `NCSession` account string of the host app, used for the NextcloudKit calls ported to 7.x.
    private(set) static var hostAccount: String = ""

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
        for other in database.allAccounts() where other.accountId != talkAccountId {
            removeTalkData(forAccountId: other.accountId)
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

    /// Account removed in the app: drops database rows, credential, cache and downloads of the Talk for it.
    static func removeTalkData(forAccountId accountId: String) {
        let database = NCDatabaseManager.sharedInstance()
        if let account = database.talkAccount(forAccountId: accountId) {
            NCAPIController.sharedInstance().removeProfileImage(forAccount: account)
            NCAPIController.sharedInstance().removeAPISessionManager(forAccount: account)
            NCChatFileController(account: account).deleteDownloadDirectory()
        }
        database.removeAccount(withAccountId: accountId)
        NCKeyChainController.sharedInstance().removeAllItems()
    }
}
