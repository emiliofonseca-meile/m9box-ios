//
//  M9 Box - actions of the Conversas push (reply, mark as read, open the chat).
//  SPDX-License-Identifier: GPL-3.0-or-later
//
//  Account and conversation come from the notification's own userInfo (put there by the NSE), never from the single
//  NOTIFICATION_DATA slot (last push wins, wrong account). The spreed API is called with the credential of that account.
//

import UIKit
import UserNotifications

enum M9TalkPushActions {

    enum Kind: Equatable {
        case reply(String)
        case markRead
    }

    /// Pure: the spreed request for an action. `POST chat/<token>` (message) or `POST chat/<token>/read` (no
    /// lastReadMessage = up to the latest).
    static func request(_ kind: Kind, baseURL: URL, authHeader: String, token: String) -> URLRequest? {
        guard !token.isEmpty, token.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        var path = "ocs/v2.php/apps/spreed/api/v1/chat/\(token)"
        var body = ""
        switch kind {
        case .reply(let text):
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let encoded = text.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            body = "message=\(encoded)"
        case .markRead:
            path += "/read"
        }
        var request = URLRequest(url: baseURL.appendingPathComponent(path), timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        request.setValue("true", forHTTPHeaderField: "OCS-APIRequest")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(M9TalkUserAgent.value, forHTTPHeaderField: "User-Agent")
        if !body.isEmpty {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(body.utf8)
        }
        return request
    }

    static func kind(for response: UNNotificationResponse) -> Kind? {
        switch response.actionIdentifier {
        case M9TalkPush.actionReply:
            return (response as? UNTextInputNotificationResponse).map { .reply($0.userText) }
        case M9TalkPush.actionRead:
            return .markRead
        default:
            return nil
        }
    }

    /// What a tap on the notification opens. A call notification with native calls off is the call of the WebView.
    @MainActor
    static func tapTarget(userInfo: [AnyHashable: Any], callsEnabled: Bool) -> M9TalkRoute.Target {
        let token = userInfo[M9TalkPush.keyToken] as? String ?? ""
        if token.isEmpty { return .home }
        if !callsEnabled, userInfo[M9TalkPush.keyType] as? String == "call" { return .call(token: token) }
        return .room(token: token)
    }

    /// Categories of the app. Nothing else in the app registers categories (setNotificationCategories replaces the set).
    static func registerCategories() {
        let reply = UNTextInputNotificationAction(identifier: M9TalkPush.actionReply, title: TalkLocalizedString("Reply", comment: ""), options: [.authenticationRequired], // M9: no reply from a locked phone
                                                  textInputButtonTitle: TalkLocalizedString("Send", comment: ""),
                                                  textInputPlaceholder: TalkLocalizedString("Reply", comment: ""))
        let read = UNNotificationAction(identifier: M9TalkPush.actionRead, title: TalkLocalizedString("Mark as read", comment: ""), options: [])
        let chat = UNNotificationCategory(identifier: M9TalkPush.categoryChat, actions: [reply, read], intentIdentifiers: [], options: [])
        UNUserNotificationCenter.current().setNotificationCategories([chat])
    }

    /// True when the response was a Conversas one (action or tap) and was taken care of; `completion` is called only
    /// after the request ends (the app may be suspended right after).
    @MainActor
    static func handle(_ response: UNNotificationResponse, completion: @escaping () -> Void) -> Bool {
        let info = response.notification.request.content.userInfo
        guard let account = info[M9TalkPush.keyAccount] as? String, let token = info[M9TalkPush.keyToken] as? String else {
            // M9: local notifications of the Talk code (upload failed, call...) are not the legacy NOTIFICATION_DATA push
            if info["localNotificationType"] != nil || info["accountId"] != nil { completion(); return true }
            return false
        }

        guard let kind = kind(for: response) else {
            if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
                M9TalkRoute.open(account: account, target: tapTarget(userInfo: info, callsEnabled: NCBrandOptions.shared.talk_native_calls_enabled))
                completion()
                return true
            }
            return false
        }

        guard let credentials = M9BoxSyncCredentials(account: account),
              let request = request(kind, baseURL: credentials.baseURL, authHeader: credentials.authHeader, token: token) else {
            completion()
            return true
        }
        let identifier = response.notification.request.identifier
        let thread = response.notification.request.content.threadIdentifier
        var background = UIBackgroundTaskIdentifier.invalid
        background = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(background) }
        M9TalkPush.isolatedSession.dataTask(with: request) { _, urlResponse, _ in
            if (urlResponse as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true {
                let center = UNUserNotificationCenter.current()
                if case .markRead = kind, !thread.isEmpty {
                    // everything of that conversation (and that account) is read now
                    center.getDeliveredNotifications { delivered in
                        center.removeDeliveredNotifications(withIdentifiers: delivered.filter { $0.request.content.threadIdentifier == thread }.map { $0.request.identifier })
                    }
                } else {
                    center.removeDeliveredNotifications(withIdentifiers: [identifier])
                }
            }
            DispatchQueue.main.async {
                completion()
                UIApplication.shared.endBackgroundTask(background)
            }
        }.resume()
        return true
    }

    /// Notification of the chat that is open on screen right now: not shown (local reinforcement; the Talk User-Agent
    /// already makes the server skip the push while the chat poll is alive).
    @MainActor
    static func isChatOpen(userInfo: [AnyHashable: Any]) -> Bool {
        guard M9TalkNativeHost.presented != nil, UIApplication.shared.applicationState == .active else { return false }
        let openAccount = M9TalkAccountBridge.hostAccount.isEmpty ? nil : M9TalkAccountBridge.hostAccount
        return M9TalkPush.shouldSuppress(userInfo: userInfo, openAccount: openAccount, openToken: NCRoomsManager.shared.chatViewController?.room.token)
    }
}
