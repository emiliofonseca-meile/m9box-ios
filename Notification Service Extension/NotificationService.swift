//
//  NotificationService.swift
//  Notification Service Extension
//
//  Created by Ivan Sein on 30.01.20.
//  Author Ivan Sein <ivan@nextcloud.com>
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

import UIKit
import UserNotifications
import NextcloudKit

class NotificationService: UNNotificationServiceExtension {
    var contentHandler: ((UNNotificationContent) -> Void)?
    var bestAttemptContent: UNMutableNotificationContent?
    var request: UNNotificationRequest?
    /// M9: the Conversas push being resolved, so a timeout still shows it as a chat notification.
    private var pendingTalk: (message: M9TalkPush.Message, account: String)?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        self.contentHandler = contentHandler
        self.request = request
        bestAttemptContent = (request.content.mutableCopy() as? UNMutableNotificationContent)

        NextcloudKit.configureLogger(logLevel: .verbose)

        if let bestAttemptContent = bestAttemptContent {
            bestAttemptContent.title = ""
            bestAttemptContent.body = "M9 Box notification"
            do {
                if let message = bestAttemptContent.userInfo["subject"] as? String {
                    for tableAccount in NCManageDatabase.shared.getAllTableAccount() {
                        guard let privateKey = NCPreferences().getPushNotificationPrivateKey(account: tableAccount.account) else {
                            bestAttemptContent.body = "Error retrieving private key for \(tableAccount.account)"
                            continue
                        }

                        let prefixData = Data(privateKey.prefix(8))
                        let prefixBase64 = prefixData.base64EncodedString()
                        nkLog(debug: "🔑 Loaded private key for \(tableAccount.account): prefix(Base64)=\(prefixBase64)")

                        guard let decryptedMessage = NCPushNotificationEncryption.shared().decryptPushNotification(message, withDevicePrivateKey: privateKey) else {
                            bestAttemptContent.body = "Error decryption for \(tableAccount.account)"
                            continue
                        }
                        guard let data = decryptedMessage.data(using: .utf8) else {
                            bestAttemptContent.body = "Error decryption data utf8 for \(tableAccount.account)"
                            continue
                        }

                        if var json = try JSONSerialization.jsonObject(with: data) as? [String: AnyObject],
                           let subject = json["subject"] as? String {
                            // M9: spreed push is shown as a chat notification (design 03/12, section 4); it does not go
                            // through NOTIFICATION_DATA (a single slot, the last push would win).
                            if case .talk(let talk) = M9TalkPush.parse(json) {
                                showTalk(talk, tableAccount: tableAccount)
                                return
                            }
                            bestAttemptContent.body = subject
                            if let pref = UserDefaults(suiteName: NCBrandOptions.shared.capabilitiesGroup) {
                                json["account"] = tableAccount.account as AnyObject
                                pref.set(json, forKey: "NOTIFICATION_DATA")
                                pref.synchronize()
                            }
                        } else if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                                  case let event = M9TalkPush.parse(json), event != .other {
                            // M9: delete / delete-multiple / delete-all that came through the extension: take the
                            // delivered notifications of this account out and show nothing.
                            M9TalkPush.removeDelivered(for: event, account: tableAccount.account) { [weak self] in
                                guard let self, let content = self.bestAttemptContent else { return }
                                M9TalkPush.silence(content)
                                self.contentHandler?(content)
                                self.contentHandler = nil
                            }
                            return
                        } else {
                            bestAttemptContent.body = "Error JSON Serialization for  \(tableAccount.account)"
                        }
                        break
                    }
                }
            } catch let error as NSError {
                nkLog(error: "Failed : \(error.localizedDescription)")
            }

            contentHandler(bestAttemptContent)
        }
    }

    // MARK: - M9 Conversas

    private func showTalk(_ talk: M9TalkPush.Message, tableAccount: tableAccount) {
        guard let content = bestAttemptContent else { return }
        let account = tableAccount.account

        // account without a "Conversas available" result (never probed, or Basic; same app group as the plan gate):
        // nothing of the conversation is shown, only a neutral notification
        if !M9TalkPush.isAvailable(account: account, defaults: M9TalkPush.sharedDefaults(group: NCBrandOptions.shared.capabilitiesGroup)) {
            M9TalkPush.neutral(content, account: account)
            contentHandler?(content)
            contentHandler = nil
            return
        }

        pendingTalk = (talk, account)
        // the exact conversation / sender names come from the server notification; the push subject is the fallback
        let urlBase = tableAccount.urlBase
        let user = tableAccount.user
        let password = NCPreferences().getPassword(account: account)
        guard talk.nid > 0, !urlBase.isEmpty, !password.isEmpty,
              let url = URL(string: urlBase + "/ocs/v2.php/apps/notifications/api/v2/notifications/\(talk.nid)?format=json"),
              let token = "\(user):\(password)".data(using: .utf8)?.base64EncodedString() else {
            finishTalk(names: (nil, nil))
            return
        }
        var request = URLRequest(url: url, timeoutInterval: 6)
        request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("true", forHTTPHeaderField: "OCS-APIRequest")
        request.setValue(M9TalkUserAgent.value, forHTTPHeaderField: "User-Agent")
        M9TalkPush.isolatedSession.dataTask(with: request) { [weak self] data, _, _ in
            var names: (conversation: String?, sender: String?) = (nil, nil)
            if let data, let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let body = (root["ocs"] as? [String: Any])?["data"] as? [String: Any] {
                names = M9TalkPush.richNames(fromNotification: body)
            }
            self?.finishTalk(names: names)
        }.resume()
    }

    private func finishTalk(names: (conversation: String?, sender: String?)) {
        guard let pending = pendingTalk, let content = bestAttemptContent else { return }
        pendingTalk = nil
        M9TalkPush.present(pending.message, account: pending.account, names: names, into: content)
        contentHandler?(content)
        contentHandler = nil
    }

    override func serviceExtensionTimeWillExpire() {
        // Called just before the extension will be terminated by the system.
        // Use this as an opportunity to deliver your "best attempt" at modified content, otherwise the original push payload will be used.
        if pendingTalk != nil {
            finishTalk(names: (nil, nil))
            return
        }
        if let contentHandler = contentHandler, let bestAttemptContent = bestAttemptContent {
            bestAttemptContent.title = ""
            bestAttemptContent.body = "M9 Box Notification Time Will Expire"
            contentHandler(bestAttemptContent)
        }
    }
}
