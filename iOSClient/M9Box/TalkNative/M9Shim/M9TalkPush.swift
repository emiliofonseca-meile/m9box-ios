//
//  M9 Box - Conversas push, shared by the app and the Notification Service Extension.
//  SPDX-License-Identifier: GPL-3.0-or-later
//
//  Foundation + UserNotifications only: the NSE has ~24 MB and must not load the Talk code or its Realm.
//  One registration only (design 03/12, section 4): the app's own (NSE + PushKit). The spreed push arrives through it
//  and is shown here as a chat notification. Payload format: spreed `lib/Notification/Notifier.php` through the
//  notifications app `Push.php` (encrypted `subject` -> JSON with nid, app, subject, type, id; delete variants have no
//  `app`).
//

import Foundation
import UserNotifications

enum M9TalkPush {

    static let appId = "spreed"
    /// The extension does not have the app strings: the language is read from the preferred ones.
    static var fallbackTitle: String {
        switch Locale.preferredLanguages.first?.prefix(2) {
        case "pt": return "Conversas"
        case "es": return "Conversaciones"
        default: return "Conversations"
        }
    }

    /// One session for every request made with a Basic header by hand (plan probe, push actions, extension): no cookie
    /// jar, no cache, so the credentials of one account never ride on the cookie of another.
    static let isolatedSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()
    static let categoryChat = "M9_TALK_CHAT"
    static let actionReply = "M9_TALK_REPLY"
    static let actionRead = "M9_TALK_READ"

    /// Added to the notification `userInfo` (the original keys, `subject` included, stay as they came).
    static let keyAccount = "m9TalkAccount"
    static let keyToken = "m9TalkToken"
    static let keyNid = "m9TalkNid"
    static let keyType = "m9TalkType"

    struct Message: Equatable {
        let nid: Int
        let token: String
        let type: String
        /// First line of the push subject, e.g. "Ana in Equipe" or "Ana" (private chat). Empty when it has one line.
        let headline: String
        let text: String
    }

    enum Event: Equatable {
        case delete(nid: Int)
        case deleteMultiple(nids: [Int])
        case deleteAll
        case talk(Message)
        /// Not for Conversas (files, activity, admin...): the app keeps its own handling.
        case other
    }

    // MARK: - Parse

    static func parse(_ json: [String: Any]) -> Event {
        if json["app"] as? String == appId {
            let subject = json["subject"] as? String ?? ""
            let lines = subject.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let multi = lines.count > 1
            return .talk(Message(nid: int(json["nid"]), token: json["id"] as? String ?? "", type: json["type"] as? String ?? "",
                                 headline: multi ? lines[0] : "", text: multi ? lines[1] : subject))
        }
        if json["delete"] != nil { return .delete(nid: int(json["nid"])) }
        if json["delete-all"] != nil { return .deleteAll }
        if json["delete-multiple"] != nil { return .deleteMultiple(nids: (json["nids"] as? [Any] ?? []).map(int)) }
        return .other
    }

    private static func int(_ value: Any?) -> Int {
        if let number = value as? NSNumber { return number.intValue }
        return (value as? String).flatMap(Int.init) ?? 0
    }

    /// `subjectRichParameters` of `GET notifications/api/v2/notifications/<nid>`: the exact conversation name and sender,
    /// which the localized subject line ("{user} in {call}") can not give reliably.
    static func richNames(fromNotification data: [String: Any]) -> (conversation: String?, sender: String?) {
        let parameters = data["subjectRichParameters"] as? [String: Any]
        let conversation = (parameters?["call"] as? [String: Any])?["name"] as? String
        let sender = ((parameters?["user"] ?? parameters?["guest"]) as? [String: Any])?["name"] as? String
        return (conversation, sender)
    }

    // MARK: - Present

    /// Thread = account + conversation: the same token on two accounts never groups together.
    static func threadIdentifier(account: String, token: String) -> String { "m9talk|\(account)|\(token)" }

    static func present(_ message: Message, account: String, names: (conversation: String?, sender: String?) = (nil, nil),
                        into content: UNMutableNotificationContent) {
        var title = message.headline
        var body = message.text
        if let conversation = names.conversation, !conversation.isEmpty {
            title = conversation
            // group chat: who wrote it goes before the text; private chat (title is the person) does not repeat it
            if let sender = names.sender, !sender.isEmpty, sender != conversation, message.type == "chat" || message.type == "reminder" {
                body = "\(sender): \(message.text)"
            }
        }
        content.title = title.isEmpty ? fallbackTitle : title
        content.body = body
        content.sound = .default
        if !message.token.isEmpty {
            content.threadIdentifier = threadIdentifier(account: account, token: message.token)
            if message.type == "chat" { content.categoryIdentifier = categoryChat }
        }
        var info = content.userInfo
        info[keyAccount] = account
        info[keyToken] = message.token
        info[keyNid] = message.nid
        info[keyType] = message.type
        content.userInfo = info
    }

    /// What the NSE hands back when the push must not be seen (account without Conversas, delete push that got here).
    /// Without the notification filtering entitlement iOS has no real "drop": this is the emptiest content possible.
    static func silence(_ content: UNMutableNotificationContent) {
        content.title = ""
        content.subtitle = ""
        content.body = ""
        content.sound = nil
        content.badge = nil
        content.attachments = []
        content.categoryIdentifier = ""
        content.threadIdentifier = ""
    }

    /// What the NSE shows for a spreed push of an account without a "Conversas available" result (never probed, or Basic):
    /// no message text and no conversation name. Without the filtering entitlement iOS cannot drop it, and an empty banner
    /// is worse than a neutral one.
    static func neutral(_ content: UNMutableNotificationContent, account: String) {
        silence(content)
        // the tap must be consumed by M9TalkPushActions (home, which the gate blocks) and never fall to the legacy
        // NOTIFICATION_DATA slot, which may hold another account's push
        content.userInfo = [keyAccount: account, keyToken: ""]
        content.title = "M9 Box"
        switch Locale.preferredLanguages.first?.prefix(2) {
        case "pt": content.body = "Nova notificação"
        case "es": content.body = "Nueva notificación"
        default: content.body = "New notification"
        }
        content.sound = .default
    }

    // MARK: - Delete

    /// Delivered notifications that a delete push removes: only this account's; `deleteAll` is "all of this account".
    static func identifiersToRemove(for event: Event, account: String, delivered: [(id: String, userInfo: [AnyHashable: Any])]) -> [String] {
        let nids: Set<Int>?
        switch event {
        case .delete(let nid): nids = [nid]
        case .deleteMultiple(let list): nids = Set(list)
        case .deleteAll: nids = nil
        default: return []
        }
        return delivered.filter { item in
            // delete-all also clears what is not Conversas (Files, Calendar...: they carry no account key and cannot be
            // scoped), as the app always did; notifications of Conversas of other accounts stay
            if nids == nil, item.userInfo[keyAccount] == nil { return true }
            guard item.userInfo[keyAccount] as? String == account else { return false }
            guard let nids else { return true }
            return nids.contains(item.userInfo[keyNid] as? Int ?? -1)
        }.map(\.id)
    }

    static func removeDelivered(for event: Event, account: String, completion: (() -> Void)? = nil) {
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { notifications in
            let delivered = notifications.map { (id: $0.request.identifier, userInfo: $0.request.content.userInfo) }
            let ids = identifiersToRemove(for: event, account: account, delivered: delivered)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
            completion?()
        }
    }

    // MARK: - Open chat (local suppression)

    /// A chat notification is not shown while that very chat is open on screen for that account.
    static func shouldSuppress(userInfo: [AnyHashable: Any], openAccount: String?, openToken: String?) -> Bool {
        guard let openAccount, let openToken, !openToken.isEmpty else { return false }
        return userInfo[keyAccount] as? String == openAccount && userInfo[keyToken] as? String == openToken
    }

    // MARK: - Plan gate (shared with the NSE through the app group)

    static let gateKeyPrefix = "m9TalkPlanGate."
    static func gateKey(_ account: String) -> String { gateKeyPrefix + account }

    /// The gate lives in the app group so the NSE reads it too. Results saved by the previous build (standard
    /// defaults) are copied once, so an update does not hide Conversas until the next probe.
    static func sharedDefaults(group: String) -> UserDefaults {
        guard let shared = UserDefaults(suiteName: group) else { return .standard }
        for (key, value) in UserDefaults.standard.dictionaryRepresentation() where key.hasPrefix(gateKeyPrefix) && shared.object(forKey: key) == nil {
            shared.set(value, forKey: key)
        }
        return shared
    }

    /// Strict (design section 1): only a stored "available" shows the content; no result (never probed) or Basic does not.
    /// M9: this used to be lenient (nothing known = show), which leaked the text of a conversation of an account that
    /// the gate never cleared.
    static func isAvailable(account: String, defaults: UserDefaults) -> Bool {
        defaults.dictionary(forKey: gateKey(account))?["available"] as? Bool ?? false
    }
}
