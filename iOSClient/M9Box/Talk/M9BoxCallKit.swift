//
//  M9 Box - Chamadas do Conversas como ligação nativa do iPhone.
//  SPDX-License-Identifier: GPL-3.0-or-later
//
//  O servidor de push (<Box>/m9push) manda um push VoIP (PushKit) quando alguém liga no Talk.
//  O iOS exige reportar a chamada ao CallKit DENTRO do handler, senão derruba o app e deixa de
//  entregar VoIP; por isso o relato acontece antes de qualquer outra coisa. O `subject` vem
//  cifrado com a chave da conta (a mesma da Notification Service Extension).
//  Chave de chamada nativa LIGADA: o toque é do CallKitManager do Talk (reportToTalk). DESLIGADA (lojas): o app não tem
//  chamada nenhuma, então o push VoIP é reportado e encerrado na hora (o iOS exige o relato) e vira um aviso comum que
//  abre a conversa. Nunca há tela web de chamada.
//

import UIKit
import PushKit
import CallKit
import NextcloudKit

final class M9BoxCallKit: NSObject, PKPushRegistryDelegate, CXProviderDelegate {

    static let shared = M9BoxCallKit()

    /// M9: one CXProvider only. It is created on first use, so with `talk_native_calls_enabled` on (the Talk
    /// CallKitManager owns the ring) this one never exists.
    /// M9: how many CXProviders this class made (tests: with native calls off it is exactly 1, and CallKitManager none).
    nonisolated(unsafe) private(set) static var providersCreated = 0
    private lazy var provider: CXProvider = {
        Self.providersCreated += 1
        let config = CXProviderConfiguration()
        config.supportsVideo = true
        config.maximumCallsPerCallGroup = 1
        config.supportedHandleTypes = [.generic]
        let provider = CXProvider(configuration: config)
        provider.setDelegate(self, queue: .main)
        return provider
    }()
    private var registry: PKPushRegistry?

    private override init() { super.init() }

    /// Chamar no launch: o iOS só entrega VoIP depois do registro.
    func start() {
        guard registry == nil else { return }
        // M9: the provider that owns the ring exists from launch (answering from the lock screen needs its delegate)
        if NCBrandOptions.shared.talk_native_calls_enabled { _ = CallKitManager.shared } else { _ = provider }
        registry = PKPushRegistry(queue: .main)
        registry?.delegate = self
        registry?.desiredPushTypes = [.voIP]
    }

    // MARK: - PushKit

    func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        let token = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        NCPreferences().deviceTokenVoipPushNotification = token
        Task.detached {
            for tbl in await NCManageDatabase.shared.getAllTableAccountAsync() {
                await NCPushNotification.shared.subscribingNextcloudServerPushNotification(account: tbl.account, urlBase: tbl.urlBase)
            }
        }
    }

    func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        if type == .voIP { NCPreferences().deviceTokenVoipPushNotification = "" }
    }

    func pushRegistry(_ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload, for type: PKPushType, completion: @escaping () -> Void) {
        guard type == .voIP else { return completion() }
        let message = payload.dictionaryPayload["subject"] as? String
        let info = decrypt(message)

        // M9: native calls on: the ring is the Talk CallKitManager (a single CXProvider), the push is handed over.
        if NCBrandOptions.shared.talk_native_calls_enabled { return reportToTalk(info, completion: completion) }

        // M9: native calls off: there is no call UI. iOS requires every VoIP push to end in a reported call, so it is
        // reported and closed at once; a ringing call (not a removal) is left as a notice that opens the conversation.
        let isRemoval = info?["delete"] as? Bool == true || info?["delete-all"] as? Bool == true || info?["delete-multiple"] != nil
        let uuid = UUID()
        report(uuid: uuid, name: "M9 Box") { _ in self.provider.reportCall(with: uuid, endedAt: nil, reason: .remoteEnded) }
        if isRemoval { Self.removeCallNotice(info) } else { Self.postCallNotice(info) }
        completion()
    }

    /// A call that was cancelled or answered elsewhere: its notice leaves the lock screen (a "delete-multiple" push names
    /// no single call, so only the single-call removals clear one).
    static func callNoticeIdentifier(account: String, token: String) -> String { "m9call-\(account)-\(token)" }

    static func callNoticeToken(_ info: [String: Any]?) -> String { info?["id"] as? String ?? info?["objectId"] as? String ?? "" }

    private static func removeCallNotice(_ info: [String: Any]?) {
        let token = callNoticeToken(info)
        guard !token.isEmpty else { return }
        let id = callNoticeIdentifier(account: info?["account"] as? String ?? "", token: token)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }

    /// The notice of a call with the native calls off. Plan gate clear: the same conversation notification as a chat one.
    /// Gate not answered yet (app just started): a neutral notice without subject or names (it still opens the
    /// conversation), so the call is never silent. Gate says no Conversas: nothing.
    static func callNoticeRequest(_ info: [String: Any]?, gate: M9TalkPlanGate = .shared) -> UNNotificationRequest? {
        let account = info?["account"] as? String ?? ""
        let token = callNoticeToken(info)
        guard !token.isEmpty, !gate.isKnownUnavailable(account: account) else { return nil }
        let content = UNMutableNotificationContent()
        if gate.isAvailable(account: account) {
            let subject = info?["subject"] as? String ?? ""
            M9TalkPush.present(M9TalkPush.Message(nid: (info?["nid"] as? NSNumber)?.intValue ?? 0, token: token, type: "call",
                                                  headline: "", text: subject), account: account, into: content)
        } else {
            M9TalkPush.neutral(content, account: account)
            content.sound = .default
            content.userInfo = [M9TalkPush.keyAccount: account, M9TalkPush.keyToken: token, M9TalkPush.keyType: "call"]
        }
        return UNNotificationRequest(identifier: callNoticeIdentifier(account: account, token: token), content: content, trigger: nil)
    }

    private static func postCallNotice(_ info: [String: Any]?) {
        guard let request = callNoticeRequest(info) else {
            NCLog.log("M9 call push without notice (token empty or account without Conversas)")
            return
        }
        UNUserNotificationCenter.current().add(request) { error in
            if let error { NCLog.log("M9 call notice failed: \(error.localizedDescription)") }
        }
    }

    /// Native calls on. PushKit requires every VoIP push to end in a reported call, so what is not a ringing call (a
    /// removal, an account without Conversas) goes to the Talk "report and end" path.
    private func reportToTalk(_ info: [String: Any]?, completion: @escaping () -> Void) {
        let talk = NCNotificationController.sharedInstance()
        var payload = info ?? [:]
        let account = payload.removeValue(forKey: "account") as? String ?? ""
        // M9: a call is open on another account: prepare() would drop that account's Talk data under the live call.
        // The new ring is reported and closed (cancelled-call notice); the open call stays as it is.
        if NCRoomsManager.shared.callViewController != nil, !M9TalkAccountBridge.hostAccount.isEmpty, M9TalkAccountBridge.hostAccount != account,
           payload["app"] as? String == M9TalkPush.appId, payload["type"] as? String == "call",
           let token = payload["id"] as? String, let accountId = M9TalkAccountBridge.talkAccountId(hostAccount: account) {
            return CallKitManager.sharedInstance().reportIncomingCallWhileInCallOfAnotherAccount(token, forAccountId: accountId, completion: completion)
        }
        // M9: prepare() switches the Talk to this account (drops the pending uploads of the other one): never under an open
        // chat of another account. Close that host first, then report the call.
        if M9TalkAccountBridge.isOtherAccountPresented(account, presented: M9TalkNativeHost.presented != nil,
                                                       hostAccount: M9TalkAccountBridge.hostAccount) {
            Task { @MainActor in
                M9TalkNativeHost.close(animated: false) {
                    M9TalkAccountBridge.forgetHostAccount()
                    self.reportToTalk(info, completion: completion)
                }
            }
            return
        }
        guard payload["app"] as? String == M9TalkPush.appId, payload["type"] as? String == "call",
              !M9TalkPlanGate.shared.isKnownUnavailable(account: account),
              let data = try? JSONSerialization.data(withJSONObject: payload), let json = String(data: data, encoding: .utf8),
              let talkAccount = M9TalkAccountBridge.prepare(hostAccount: account),
              let push = TalkNCPushNotification(fromDecryptedString: json, withAccountId: talkAccount.accountId) else {
            return talk.showIncomingCallForOldAccount(completion: completion)
        }
        M9Calls.resumeSignaling(forAccountId: talkAccount.accountId)
        talk.showIncomingCall(forPushNotification: push, completion: completion)
    }

    private func report(uuid: UUID, name: String, completion: @escaping (Error?) -> Void) {
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: name)
        update.localizedCallerName = name
        update.hasVideo = true
        provider.reportNewIncomingCall(with: uuid, update: update, completion: completion)
    }

    /// Decifra o `subject` com a chave privada de cada conta; devolve o JSON + a conta que abriu.
    private func decrypt(_ message: String?) -> [String: Any]? {
        guard let message else { return nil }
        for tbl in NCManageDatabase.shared.getAllTableAccount() {
            guard let key = NCPreferences().getPushNotificationPrivateKey(account: tbl.account),
                  let plain = NCPushNotificationEncryption.shared().decryptPushNotification(message, withDevicePrivateKey: key),
                  var json = (try? JSONSerialization.jsonObject(with: Data(plain.utf8))) as? [String: Any] else { continue }
            json["account"] = tbl.account
            return json
        }
        return nil
    }

    // MARK: - CallKit

    func providerDidReset(_ provider: CXProvider) {}
}
