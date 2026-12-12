import UIKit

/// M9: link of a Box meeting (`https://box.<client>/call/<token>`) inside the app.
///
/// The Box page hands the user to `m9box://call?host=<box host>&token=<token>`. The calendar events the app writes
/// carry the same target after the identity marker: `m9box://<base64>?call=<token>&host=<host>`. Any app can register
/// `m9box://`, so a link is only a HINT: it never makes the app send a credential to its host and it never opens a
/// server that is not one of the logged-in accounts.
enum M9CallLink {

    struct Target: Equatable {
        let host: String
        let token: String
    }

    // MARK: - Parse

    static func isValidToken(_ token: String) -> Bool {
        (4...32).contains(token.utf8.count) && token.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) }
    }

    /// Plain DNS name (letters, digits, dots, hyphens), at least two labels; never a path, port or user info.
    static func isValidHost(_ host: String) -> Bool {
        guard host.utf8.count <= 253 else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2 && labels.allSatisfy { label in
            (1...63).contains(label.utf8.count) && !label.hasPrefix("-") && !label.hasSuffix("-")
                && label.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 }
        }
    }

    static func make(host: String, token: String) -> Target? {
        let host = host.lowercased()
        return isValidHost(host) && isValidToken(token) ? Target(host: host, token: token) : nil
    }

    /// True for `m9box://call...` and for a calendar marker that carries a target (`?call=`).
    static func isCallURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "m9box" else { return false }
        return url.host?.lowercased() == "call" || queryValue("call", in: url) != nil
    }

    /// `m9box://call?host=..&token=..` or `m9box://<marker>?call=<token>&host=<host>`. nil when it is neither or invalid.
    static func target(from url: URL) -> Target? {
        guard isCallURL(url) else { return nil }
        let isCanonical = url.host?.lowercased() == "call"
        guard let host = queryValue("host", in: url), let token = queryValue(isCanonical ? "token" : "call", in: url) else { return nil }
        return make(host: host, token: token)
    }

    private static func queryValue(_ name: String, in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    private static let webLink = try? NSRegularExpression(pattern: #"https?://([A-Za-z0-9.-]+)/(?:index\.php/)?call/([A-Za-z0-9]{4,32})(?![A-Za-z0-9])"#)

    /// First `https://<host>/call/<token>` (or `/index.php/call/<token>`) of the texts, in the order given.
    static func target(inTexts texts: [String?]) -> Target? {
        for text in texts.compactMap({ $0 }) {
            let range = NSRange(text.startIndex..., in: text)
            for match in webLink?.matches(in: text, range: range) ?? [] {
                if let host = Range(match.range(at: 1), in: text), let token = Range(match.range(at: 2), in: text),
                   let target = make(host: String(text[host]), token: String(text[token])) { return target }
            }
        }
        return nil
    }

    // MARK: - Calendar marker

    /// The identity of a synced event is the marker WITHOUT the query; the query only carries the target.
    static func normalise(marker: String) -> String {
        marker.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? marker
    }

    static func marker(base: String, target: Target?) -> String {
        guard let target else { return base }
        return "\(base)?call=\(target.token)&host=\(target.host)"
    }

    // MARK: - Account by host

    struct Candidate: Equatable {
        let account: String
        let host: String
    }

    enum Resolution: Equatable {
        /// An account whose own server is exactly the link host.
        case exact(String)
        /// No exact host (alias): ask each of these accounts, at their own server, whether they see the room.
        case probe([String])
        case none
    }

    /// `active` wins when several accounts share the host.
    static func resolve(host: String, candidates: [Candidate], active: String? = nil) -> Resolution {
        let same = candidates.filter { $0.host.lowercased() == host.lowercased() }
        if let account = same.first(where: { $0.account == active }) ?? same.first { return .exact(account.account) }
        return candidates.isEmpty ? .none : .probe(candidates.map(\.account))
    }

    /// The first account (in list order) that sees the room. `sees` runs for all of them at once.
    static func firstAccountSeeingRoom(_ accounts: [String], sees: @escaping @Sendable (String) async -> Bool) async -> String? {
        let results = await withTaskGroup(of: (Int, Bool).self) { group -> [Int: Bool] in
            for (index, account) in accounts.enumerated() { group.addTask { (index, await sees(account)) } }
            var all = [Int: Bool]()
            for await (index, seen) in group { all[index] = seen }
            return all
        }
        return accounts.indices.first { results[$0] == true }.map { accounts[$0] }
    }
}

// MARK: - Router

/// Opens a Box meeting link: account, plan gate, the chat of the room and, when a call is going on, the call.
@MainActor
enum M9CallLinkRouter {

    enum Room: Equatable {
        case found(hasCall: Bool, recordingConsent: Bool)
        case notFound
        case unreachable
    }

    private static var running = false

    /// Entry of the scene (warm, background and cold start): a link that is not valid says so, it never crashes.
    static func open(_ url: URL) {
        NSLog("M9CallLink: open (valid=\(M9CallLink.target(from: url) != nil))")
        guard let target = M9CallLink.target(from: url) else {
            Task { await waitForInterface(); alert("This link is not valid.") }
            return
        }
        guard !running else { return }
        running = true
        Task {
            defer { running = false }
            await handle(target)
        }
    }

    private static func handle(_ target: M9CallLink.Target) async {
        let notInApp = "This meeting is from an account that is not in the app. Sign in with that account in M9 Box and tap the link again."
        guard await waitForInterface() else { return alert(notInApp) }
        let database = NCManageDatabase.shared
        let candidates = database.getAllTableAccount().compactMap { row -> M9CallLink.Candidate? in
            guard M9BoxSyncCredentials(account: row.account) != nil, let host = URL(string: row.urlBase)?.host else { return nil }
            return M9CallLink.Candidate(account: row.account, host: host)
        }
        var info: Room?
        let account: String?
        switch M9CallLink.resolve(host: target.host, candidates: candidates, active: database.getActiveTableAccount()?.account) {
        case .exact(let found):
            account = found
            info = await room(account: found, token: target.token)
            if info == .notFound { return alert("The meeting was not found in this account.") }
        case .probe(let accounts):
            let token = target.token
            account = await M9CallLink.firstAccountSeeingRoom(accounts) {
                if case .found = await room(account: $0, token: token, timeout: 6) { return true }
                return false
            }
            if let account { info = await room(account: account, token: token) }
        case .none:
            account = nil
        }
        guard let account else { return alert(notInApp) }
        guard await M9TalkPlanGate.shared.ensure(account: account) else { return alert("This account does not include Conversas. Ask the administrator.") }

        let token = target.token
        M9TalkRoute.open(account: account, target: .call(token: token)) {
            // the call in progress is joined as the in-app button does (native screen only); without it the chat stays
            guard NCBrandOptions.shared.talk_native_calls_enabled, case .found(true, false)? = info,
                  !NCRoomsManager.shared.isCallOngoing(withCallToken: token),
                  let talkAccount = M9TalkAccountBridge.talkAccountId(hostAccount: account) else { return }
            NCRoomsManager.shared.joinCall(withCallToken: token, withAccountId: talkAccount, withVideo: false, asInitiator: false, silently: false, recordingConsent: false)
        }
    }

    // MARK: - Server (the account's OWN server and credential, never the link host)

    static func room(account: String, token: String, timeout: TimeInterval = 8) async -> Room {
        guard let credentials = M9BoxSyncCredentials(account: account),
              let url = URL(string: credentials.baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/ocs/v2.php/apps/spreed/api/v4/room/\(token)?format=json") else { return .unreachable }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("true", forHTTPHeaderField: "OCS-APIRequest")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(credentials.authHeader, forHTTPHeaderField: "Authorization")
        request.setValue(M9TalkUserAgent.value, forHTTPHeaderField: "User-Agent")
        guard let (body, response) = try? await M9TalkPush.isolatedSession.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return .unreachable }
        NSLog("M9CallLink: room answer status=\(status)")
        return parse(status: status, body: body)
    }

    nonisolated static func parse(status: Int, body: Data) -> Room {
        switch status {
        case 200..<300:
            let data = (((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["ocs"] as? [String: Any])?["data"] as? [String: Any]
            let hasCall = (data?["hasCall"] as? Bool) ?? false
            return .found(hasCall: hasCall, recordingConsent: ((data?["recordingConsent"] as? Int) ?? 0) != 0)
        case 403, 404: return .notFound
        default: return .unreachable
        }
    }

    // MARK: - UI

    /// Cold start: the link waits (at most 25 s) for the main screen of a logged-in app; false when there is none.
    @discardableResult
    private static func waitForInterface() async -> Bool {
        for _ in 0..<83 {
            if !maintenanceMode, UIApplication.shared.mainAppWindow?.rootViewController is NCMainTabBarController { return true }
            try? await Task.sleep(for: .milliseconds(300))
        }
        // no account (login screen) or still blocked: the message is the answer
        return false
    }

    private static func alert(_ key: String) {
        guard let window = UIApplication.shared.mainAppWindow ?? UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first }).first,
              var top = window.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let controller = UIAlertController(title: TalkLocalizedString("Meeting", comment: ""), message: TalkLocalizedString(key, comment: ""), preferredStyle: .alert)
        controller.addAction(UIAlertAction(title: NSLocalizedString("_ok_", comment: ""), style: .default))
        top.present(controller, animated: true)
    }
}
