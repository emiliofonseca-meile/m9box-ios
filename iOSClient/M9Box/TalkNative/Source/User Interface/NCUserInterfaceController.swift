//
// SPDX-FileCopyrightText: 2020 Nextcloud GmbH and Nextcloud contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import UIKit
import JDStatusBarNotification

public typealias PresentCallControllerCompletionBlock = () -> Void

@objcMembers class NCUserInterfaceController: NSObject {

    var mainViewController: NCSplitViewController!
    var roomsTableViewController: RoomsTableViewController!

    private var pendingPushNotification: TalkNCPushNotification?
    private var pendingCallKitCall: [String: Any]?
    private var pendingLocalNotification: [AnyHashable: Any]?
    private var pendingURL: NSURLComponents?
    private var waitingForServerCapabilities = false

    static let shared = NCUserInterfaceController()

    class func sharedInstance() -> NCUserInterfaceController {
        return shared
    }

    override private init() {
        super.init()

        let notificationCenter = NotificationCenter.default
        notificationCenter.addObserver(self, selector: #selector(appStateHasChanged(_:)), name: .NCAppStateHasChangedNotification, object: nil)
        notificationCenter.addObserver(self, selector: #selector(connectionStateHasChanged(_:)), name: .NCConnectionStateHasChangedNotification, object: nil)
        notificationCenter.addObserver(self, selector: #selector(presentTalkNotInstalledWarningAlert), name: .NCTalkNotInstalled, object: nil)
        notificationCenter.addObserver(self, selector: #selector(presentTalkOutdatedWarningAlert), name: .NCOutdatedTalkVersion, object: nil)
        notificationCenter.addObserver(self, selector: #selector(presentServerMaintenanceModeWarning(_:)), name: .NCServerMaintenanceMode, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // M9: Conversas has no login screen of its own, the account is the one of the app (see M9TalkAccountBridge).
    func presentLoginViewController() {}

    func presentLoginViewController(forServerURL serverURL: String?, withUser user: String?) {}

    func presentLoggedOutInvalidCredentialsAlert() {
        let alert = UIAlertController(title: TalkLocalizedString("Logged out", comment: ""),
                                      message: TalkLocalizedString("Credentials for this account were no longer valid", comment: ""),
                                      preferredStyle: .alert)

        let okButton = UIAlertAction(title: TalkLocalizedString("OK", comment: ""), style: .default) { _ in
            // Check the app state here, as this alert may have blocked the login view from being presented (if no other accounts are configured)
            NCConnectionController.shared.checkAppState()
        }

        alert.addAction(okButton)
        mainViewController.present(alert, animated: true)
    }

    func presentOfflineWarningAlert() {
        let alert = UIAlertController(title: TalkLocalizedString("Disconnected", comment: ""),
                                      message: TalkLocalizedString("It seems that there is no internet connection.", comment: ""),
                                      preferredStyle: .alert)

        alert.addAction(UIAlertAction(title: TalkLocalizedString("OK", comment: ""), style: .default))
        mainViewController.present(alert, animated: true)
    }

    func presentTalkNotInstalledWarningAlert() {
        let alert = UIAlertController(title: String(format: TalkLocalizedString("%@ not installed", comment: "{app name} is not installed"), talkAppName),
                                      message: String(format: TalkLocalizedString("It seems that %@ is not installed in your server.", comment: "It seems that {app name} is not installed in your server."), talkAppName),
                                      preferredStyle: .alert)

        // M9: informs and closes, no logout
        let okButton = UIAlertAction(title: TalkLocalizedString("OK", comment: ""), style: .default) { _ in
            Task { @MainActor in M9TalkNativeHost.close() }
        }

        alert.addAction(okButton)
        mainViewController.present(alert, animated: true)
    }

    func presentTalkOutdatedWarningAlert() {
        let alert = UIAlertController(title: String(format: TalkLocalizedString("%@ version not supported", comment: "{app name} version not supported"), talkAppName),
                                      message: String(format: TalkLocalizedString("Please update your server with the latest %@ version available.", comment: "Please update your server with the latest {app name} version available."), talkAppName),
                                      preferredStyle: .alert)

        // M9: informs and closes, no logout
        let okButton = UIAlertAction(title: TalkLocalizedString("OK", comment: ""), style: .default) { _ in
            Task { @MainActor in M9TalkNativeHost.close() }
        }

        alert.addAction(okButton)
        mainViewController.present(alert, animated: true)
    }

    func presentAccountNotConfiguredAlert(forUser user: String?, inServer server: String?) {
        let alert = UIAlertController(title: TalkLocalizedString("Account not configured", comment: ""),
                                      message: String(format: TalkLocalizedString("There is no account for user %@ in server %@ configured in this app.", comment: ""), user ?? "", server ?? ""),
                                      preferredStyle: .alert)

        alert.addAction(UIAlertAction(title: TalkLocalizedString("OK", comment: ""), style: .default))
        mainViewController.present(alert, animated: true)
    }

    func presentServerMaintenanceModeWarning(_ notification: Notification) {
        let activeAccount = NCDatabaseManager.sharedInstance().activeAccount()
        let accountId = notification.userInfo?["accountId"] as? String

        if let accountId, activeAccount.accountId == accountId {
            NotificationPresenter.shared().present(text: TalkLocalizedString("Server is currently in maintenance mode", comment: ""), dismissAfterDelay: 4.0, includedStyle: .error)
        }
    }

    // M9: removes only the Conversas data of the account and closes the host (no server-side logout)
    func logOutAccount(withAccountId accountId: String) {
        NCSettingsController.sharedInstance().logoutAccount(withAccountId: accountId) { _ in
            Task { @MainActor in M9TalkNativeHost.close() }
        }
    }

    func logOutCurrentUser() {
        let activeAccount = NCDatabaseManager.sharedInstance().activeAccount()
        logOutAccount(withAccountId: activeAccount.accountId)
    }

    func presentChat(forLocalNotification userInfo: [AnyHashable: Any]) {
        if NCConnectionController.shared.appState != .ready {
            waitingForServerCapabilities = true
            pendingLocalNotification = userInfo
            return
        }

        NotificationCenter.default.post(name: .NCLocalNotificationJoinChat, object: self, userInfo: userInfo)
    }

    func presentChat(for pushNotification: TalkNCPushNotification) {
        if NCConnectionController.shared.appState != .ready {
            waitingForServerCapabilities = true
            pendingPushNotification = pushNotification
            return
        }

        let userInfo = ["pushNotification": pushNotification]
        NotificationCenter.default.post(name: .NCPushNotificationJoinChat, object: self, userInfo: userInfo)
    }

    func presentAlert(for pushNotification: TalkNCPushNotification) {
        if NCConnectionController.shared.appState != .ready {
            waitingForServerCapabilities = true
            pendingPushNotification = pushNotification
            return
        }

        let alert = UIAlertController(title: pushNotification.bodyForRemoteAlerts(),
                                      message: TalkLocalizedString("Do you want to join this call?", comment: ""),
                                      preferredStyle: .alert)

        let joinAudioButton = UIAlertAction(title: TalkLocalizedString("Join call (audio only)", comment: ""), style: .default) { _ in
            let userInfo = ["pushNotification": pushNotification]
            NotificationCenter.default.post(name: .NCPushNotificationJoinAudioCallAccepted, object: self, userInfo: userInfo)
        }

        let joinVideoButton = UIAlertAction(title: TalkLocalizedString("Join call with video", comment: ""), style: .default) { _ in
            let userInfo = ["pushNotification": pushNotification]
            NotificationCenter.default.post(name: .NCPushNotificationJoinVideoCallAccepted, object: self, userInfo: userInfo)
        }

        let cancelButton = UIAlertAction(title: TalkLocalizedString("Cancel", comment: ""), style: .cancel)

        joinAudioButton.setValue(UIImage(systemName: "phone"), forKey: "image")
        joinVideoButton.setValue(UIImage(systemName: "video"), forKey: "image")

        alert.addAction(joinAudioButton)
        alert.addAction(joinVideoButton)
        alert.addAction(cancelButton)

        // Do not show join call dialog until we don't handle 'hangup current call'/'join new one' properly.
        if NCRoomsManager.shared.callViewController == nil {
            mainViewController.dismiss(animated: false)
            mainViewController.present(alert, animated: true)
        } else {
            NSLog("Not showing join call dialog due to in a call.")
        }
    }

    func presentAlertViewController(_ alertViewController: UIAlertController) {
        // M9: no host (answered call that could not open it): the alert goes on whatever is on top of the app window
        guard mainViewController != nil, M9TalkNativeHost.presented != nil else {
            M9TalkNativeHost.topPresenter()?.present(alertViewController, animated: true)
            return
        }
        if let presentedViewController = mainViewController.presentedViewController, !presentedViewController.isBeingDismissed {
            // When the callview is presented, we need to show the alert this way
            presentedViewController.present(alertViewController, animated: true)
        } else {
            mainViewController.present(alertViewController, animated: true)
        }
    }

    func presentAlertIfNotPresentedAlready(_ alertViewController: UIAlertController) {
        if alertViewController != mainViewController.presentedViewController {
            presentAlertViewController(alertViewController)
        }
    }

    func presentAlert(withTitle title: String, withMessage message: String?) {
        let alertDialog = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alertDialog.addAction(UIAlertAction(title: TalkLocalizedString("OK", comment: ""), style: .default))
        presentAlertViewController(alertDialog)
    }

    func presentConversationsList() {
        guard M9TalkNativeHost.presented != nil else { return }
        mainViewController.dismiss(animated: true) { [weak self] in
            self?.popToConversationsList()
        }
    }

    func popToConversationsList() {
        mainViewController.popSecondaryColumnToRootViewController()
        mainViewController.show(.primary)
    }

    func present(_ chatViewController: ChatViewController) {
        // Present conversation list first (see presentConversationsList)
        mainViewController.dismiss(animated: true) { [weak self] in
            guard let self else { return }
            self.popToConversationsList()

            self.mainViewController.showDetailViewController(chatViewController, sender: self)
            self.roomsTableViewController.selectedRoomToken = chatViewController.room.token
        }
    }

    /// M9: the host is a modal of the app, not the window root. `block` (the join) runs only once the call screen is
    /// really presented; when the host cannot be opened or UIKit refuses the present (it then never calls the
    /// completion), `failure` runs after the timeout instead of leaving an answered call with no screen.
    func present(_ callViewController: CallViewController, completionBlock block: PresentCallControllerCompletionBlock?, failureBlock failure: (() -> Void)? = nil) {
        let token = callViewController.room.token ?? "(unknown)"
        NCLog.log("M9 answer: presenting the call screen for \(token), host presented=\(M9TalkNativeHost.presented != nil)")
        M9TalkNativeHost.guarded("present call screen", timeout: 12, attempt: { done in
            let show = {
                guard let main = self.mainViewController, M9TalkNativeHost.presented != nil else { return done(false) }
                main.dismiss(animated: false)
                #if DEBUG || M9_CALLS_TEST
                if M9TalkNativeHost.refuseCallPresentForTest { return NCLog.log("M9 answer test: present swallowed") }
                #endif
                main.present(callViewController, animated: true) { done(true) }
            }
            if M9TalkNativeHost.presented != nil { return show() }
            M9TalkNativeHost.ensurePresented(talkAccountId: callViewController.account.accountId) { ok in ok ? show() : done(false) }
        }, completion: { ok in
            if ok { block?() } else { failure?() }
        })
    }

    func presentCallKitCallInRoom(_ token: String, withVideoEnabled video: Bool) {
        var userInfo: [String: Any] = ["roomToken": token]
        userInfo["isVideoEnabled"] = video
        if NCConnectionController.shared.appState != .ready {
            waitingForServerCapabilities = true
            pendingCallKitCall = userInfo
            return
        }
        startCallKitCall(userInfo)
    }

    func startCallKitCall(_ callDict: [String: Any]) {
        guard let roomToken = callDict["roomToken"] as? String else { return }
        let video = (callDict["isVideoEnabled"] as? Bool) ?? false
        let activeAccount = NCDatabaseManager.sharedInstance().activeAccount()
        NCRoomsManager.shared.joinCall(withCallToken: roomToken, withAccountId: activeAccount.accountId, withVideo: video, asInitiator: true, silently: false, recordingConsent: false)
    }

    func presentChatForURL(_ urlComponents: NSURLComponents) {
        if NCConnectionController.shared.appState != .ready {
            waitingForServerCapabilities = true
            pendingURL = urlComponents
            return
        }

        let queryItems = (urlComponents.queryItems ?? []) as NSArray
        let server = NCUtils.value(forKey: "server", fromQueryItems: queryItems)
        let user = NCUtils.value(forKey: "user", fromQueryItems: queryItems)
        let withUser = NCUtils.value(forKey: "withUser", fromQueryItems: queryItems)
        let withRoomToken = NCUtils.value(forKey: "withRoomToken", fromQueryItems: queryItems)
        let account = NCDatabaseManager.sharedInstance().talkAccount(forUserId: user ?? "", inServer: server ?? "")

        guard let account else {
            presentAccountNotConfiguredAlert(forUser: user, inServer: server)
            return
        }

        var userInfo: [String: Any] = ["accountId": account.accountId]
        if let withUser {
            userInfo["withUser"] = withUser
        } else if let withRoomToken {
            userInfo["withRoomToken"] = withRoomToken
        } else {
            return
        }

        NotificationCenter.default.post(name: .NCURLWantsToOpenConversation, object: self, userInfo: userInfo)
    }

    func presentSettingsViewController() {
        // Present settings only after a possible previous modal finished dismissing,
        // otherwise UIKit refuses the presentation (see presentConversationsList)
        mainViewController.dismiss(animated: true) { [weak self] in
            guard let self else { return }

            self.popToConversationsList()

            let storyboard = UIStoryboard(name: "TalkMain", bundle: nil)
            let settingsNC = storyboard.instantiateViewController(withIdentifier: "settingsNC")
            self.mainViewController.present(settingsNC, animated: true)
        }
    }

    func presentShareLinkDialog(for room: NCRoom, inViewContoller viewController: UITableViewController?, for indexPath: IndexPath?) {
        guard let roomLinkURL = room.linkURL else {
            return
        }

        let items = [roomLinkURL]
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)

        let emailSubject = String(format: TalkLocalizedString("%@ invitation", comment: ""), talkAppName)
        controller.setValue(emailSubject, forKey: "subject")

        // Presentation on iPads
        if let viewController, let indexPath {
            controller.popoverPresentationController?.sourceView = viewController.tableView
            controller.popoverPresentationController?.sourceRect = viewController.tableView.rectForRow(at: indexPath)
        }

        if let viewController {
            viewController.present(controller, animated: true)
        } else {
            mainViewController.present(controller, animated: true)
        }

        controller.completionWithItemsHandler = { _, _, _, error in
            if let error {
                NSLog("An Error occured sharing room: %@, %@", error.localizedDescription, (error as NSError).localizedFailureReason ?? "")
            }
        }
    }

    func presentVoiceRoomJoinAlert(for room: NCRoom) {
        let alert = UIAlertController(title: room.displayName,
                                      message: TalkLocalizedString("How do you want to join the call?", comment: ""),
                                      preferredStyle: .actionSheet)

        let audioAction = UIAlertAction(title: TalkLocalizedString("Audio only", comment: "Join a call in audio only mode"), style: .default) { _ in
            self.startCall(in: room, withVideo: false)
        }

        let videoAction = UIAlertAction(title: TalkLocalizedString("Video call", comment: "Join a call in video call mode"), style: .default) { _ in
            self.startCall(in: room, withVideo: true)
        }

        let cancelAction = UIAlertAction(title: TalkLocalizedString("Cancel", comment: ""), style: .cancel)

        audioAction.setValue(UIImage(systemName: "mic"), forKey: "image")
        videoAction.setValue(UIImage(systemName: "video"), forKey: "image")

        alert.addAction(audioAction)
        alert.addAction(videoAction)
        alert.addAction(cancelAction)

        presentAlertViewController(alert)
    }

    private func startCall(in room: NCRoom, withVideo video: Bool) {
        let startCall = {
            CallKitManager.sharedInstance().startCall(room.token, withVideoEnabled: video, andDisplayName: room.displayName, asInitiator: true, silently: true, recordingConsent: true, withAccountId: room.account?.accountId ?? "")
        }

        if room.recordingConsent {
            presentRecordingConsentAlert(for: room) { confirmed in
                if confirmed {
                    startCall()
                }
            }
        } else {
            startCall()
        }
    }

    func presentRecordingConsentAlert(for room: NCRoom, confirmed completion: ((Bool) -> Void)?) {
        let title = "⚠️ " + TalkLocalizedString("The call might be recorded", comment: "")
        let message = TalkLocalizedString("The recording might include your voice, video from camera, and screen share. Your consent is required before joining the call.", comment: "")

        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)

        let joinAction = UIAlertAction(title: TalkLocalizedString("Give consent and join call", comment: "Give consent to the recording of the call and join that call"), style: .default) { _ in
            completion?(true)
        }

        let cancelAction = UIAlertAction(title: TalkLocalizedString("Cancel", comment: ""), style: .cancel) { _ in
            completion?(false)
        }

        alert.addAction(joinAction)
        alert.addAction(cancelAction)

        presentAlertViewController(alert)
    }

    // MARK: - Notifications

    func appStateHasChanged(_ notification: Notification) {
        guard let rawAppState = notification.userInfo?["appState"] as? Int, let appState = AppState(rawValue: rawAppState) else {
            return
        }

        if appState == .ready, waitingForServerCapabilities {
            waitingForServerCapabilities = false

            // Take and clear all pending intents before replaying one of them. Otherwise a
            // handled intent stays pending and shadows a newer one on the next
            // not-ready -> ready cycle (e.g. after an account switch)
            let pendingPushNotification = self.pendingPushNotification
            let pendingLocalNotification = self.pendingLocalNotification
            let pendingCallKitCall = self.pendingCallKitCall
            let pendingURL = self.pendingURL

            self.pendingPushNotification = nil
            self.pendingLocalNotification = nil
            self.pendingCallKitCall = nil
            self.pendingURL = nil

            if let pendingPushNotification {
                if pendingPushNotification.type == .call {
                    presentAlert(for: pendingPushNotification)
                } else {
                    presentChat(for: pendingPushNotification)
                }
            } else if let pendingLocalNotification {
                presentChat(forLocalNotification: pendingLocalNotification)
            } else if let pendingCallKitCall {
                startCallKitCall(pendingCallKitCall)
            } else if let pendingURL {
                presentChatForURL(pendingURL)
            }
        }
    }

    func connectionStateHasChanged(_ notification: Notification) {
        guard let rawConnectionState = notification.userInfo?["connectionState"] as? Int, let connectionState = ConnectionState(rawValue: rawConnectionState) else {
            return
        }

        switch connectionState {
        case .disconnected:
            NotificationPresenter.shared().present(text: TalkLocalizedString("Network not available", comment: ""), dismissAfterDelay: 4.0, includedStyle: .error)
        case .connected:
            NotificationPresenter.shared().present(text: TalkLocalizedString("Network available", comment: ""), dismissAfterDelay: 4.0, includedStyle: .success)
        default:
            break
        }
    }
}
