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

    // MARK: - Decision

    /// What the Box answered about the room, at the account's OWN server.
    enum Room: Equatable {
        case found(hasCall: Bool, recordingConsent: Bool)
        case notFound
        case unreachable
    }

    enum Outcome: Equatable {
        /// The account sees the room (`room` is always `.found`).
        case open(account: String, room: Room)
        /// The account of the exact host answered that it does not have the room: nothing opens, nothing switches.
        case notFoundInAccount
        /// The server of the exact-host account, or every probe, failed (timeout, offline, 5xx): it says nothing about
        /// the accounts, so the user is told to check the connection and tap again (D3; the chat is not opened offline).
        case unreachable
        /// No account, or the servers answered and none sees the room.
        case notInApp
    }

    static let maxProbeAccounts = 8

    private enum ProbeEvent { case answer(String, Room), timeout }

    /// Account and room for a link. Alias probes run at once, stop at the first account that sees the room, ask at
    /// most `maxProbeAccounts` accounts (the active one first) and the whole resolution takes at most `budget`.
    static func decide(host: String, candidates: [Candidate], active: String?, budget: Duration = .seconds(10),
                       room: @escaping @Sendable (String) async -> Room) async -> Outcome {
        switch resolve(host: host, candidates: candidates, active: active) {
        case .none:
            return .notInApp
        case .exact(let account):
            let answer = await room(account)
            switch answer {
            case .notFound: return .notFoundInAccount
            case .unreachable: return .unreachable
            case .found: return .open(account: account, room: answer)
            }
        case .probe(let accounts):
            let ordered = (accounts.filter { $0 == active } + accounts.filter { $0 != active }).prefix(maxProbeAccounts)
            return await probe(Array(ordered), budget: budget, room: room)
        }
    }

    private static func probe(_ accounts: [String], budget: Duration, room: @escaping @Sendable (String) async -> Room) async -> Outcome {
        await withTaskGroup(of: ProbeEvent?.self) { group -> Outcome in
            for account in accounts { group.addTask { .answer(account, await room(account)) } }
            group.addTask { (try? await Task.sleep(for: budget)) == nil ? nil : .timeout }
            var received = 0, answered = 0
            for await event in group {
                switch event {
                case .answer(let account, let answer)?:
                    received += 1
                    if case .found = answer { group.cancelAll(); return .open(account: account, room: answer) }
                    if answer == .notFound { answered += 1 }
                    if received == accounts.count { group.cancelAll(); return answered == accounts.count ? .notInApp : .unreachable }
                case .timeout?:
                    group.cancelAll()
                    return answered == accounts.count ? .notInApp : .unreachable
                case nil:
                    break
                }
            }
            return .unreachable
        }
    }
}

// MARK: - Router

/// Opens a Box meeting link: account, plan gate, the chat of the room and, when a call is going on, the call.
@MainActor
enum M9CallLinkRouter {

    typealias Room = M9CallLink.Room

    /// The latest link replaces the one still waiting or probing.
    private(set) static var current: Task<Void, Never>?
    private(set) static weak var shownAlert: UIAlertController?

    // Seams of the unit tests (the defaults are the real thing).
    static var hasAccounts: () -> Bool = { !NCManageDatabase.shared.getAllTableAccount().isEmpty }
    static var askRoom: (String, String) async -> Room = { await room(account: $0, token: $1) }
    static var showAlert: (String) async -> Void = { await alert($0) }
    static var handler: ((M9CallLink.Target) async -> Void)?

    private static let notInApp = "This meeting is from an account that is not in the app. Sign in with that account in M9 Box and tap the link again."

    /// Entry of the scene (warm, background and cold start): a link that is not valid says so, it never crashes.
    static func open(_ url: URL) {
        NSLog("M9CallLink: open (valid=\(M9CallLink.target(from: url) != nil))")
        let target = M9CallLink.target(from: url)
        current?.cancel()
        current = Task {
            guard let target else {
                if await waitUntilReady() { await showAlert("This link is not valid.") }
                return
            }
            await (handler ?? handle)(target)
        }
    }

    static func handle(_ target: M9CallLink.Target) async {
        let database = NCManageDatabase.shared
        // no account at all (fresh install, everyone logged out): the answer does not wait for the main screen
        guard hasAccounts() else { return await showAlert(notInApp) }
        guard await waitUntilReady() else {
            if !Task.isCancelled { await showAlert(notInApp) }
            return
        }

        let candidates = database.getAllTableAccount().compactMap { row -> M9CallLink.Candidate? in
            guard M9BoxSyncCredentials(account: row.account) != nil, let host = URL(string: row.urlBase)?.host else { return nil }
            return M9CallLink.Candidate(account: row.account, host: host)
        }
        let token = target.token
        let outcome = await M9CallLink.decide(host: target.host, candidates: candidates, active: database.getActiveTableAccount()?.account) {
            await askRoom($0, token)
        }
        guard !Task.isCancelled else { return }
        let account: String, info: Room
        switch outcome {
        case .open(let found, let answer): (account, info) = (found, answer)
        case .notFoundInAccount: return await showAlert("The meeting was not found in this account.")
        case .unreachable: return await showAlert("Could not open the meeting right now. Check your connection and tap the link again.")
        case .notInApp: return await showAlert(notInApp)
        }
        guard await M9TalkPlanGate.shared.ensure(account: account) else { return await showAlert("This account does not include Conversas. Ask the administrator.") }
        // the lock can have come back while the server answered
        guard await waitUntilReady(), !Task.isCancelled else { return }

        M9TalkRoute.open(account: account, target: .call(token: token)) {
            // the call in progress is joined as the in-app button does (native screen only), muted and without camera:
            // the user unmutes on the call screen. Rooms that ask for recording consent only open the chat.
            guard NCBrandOptions.shared.talk_native_calls_enabled, case .found(true, false) = info,
                  !NCRoomsManager.shared.isCallOngoing(withCallToken: token),
                  let talkAccount = M9TalkAccountBridge.talkAccountId(hostAccount: account) else { return }
            NCRoomsManager.shared.muteNextCallAtStart(token: token)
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

    /// The app passcode / biometric screen is a TOPasscodeViewController presented over the main screen.
    private static func isLocked() -> Bool {
        var top = UIApplication.shared.mainAppWindow?.rootViewController
        while let controller = top {
            if controller is TOPasscodeViewController { return true }
            top = controller.presentedViewController
        }
        return false
    }

    /// The link waits for the main screen of a logged-in app (at most 25 s; false when there is none) and for the app
    /// lock to be gone (as long as it takes: without the passcode nothing opens). False too when a newer link replaced it.
    private static func waitUntilReady() async -> Bool {
        var missing = 0, clear = 0
        while !Task.isCancelled {
            let main = !maintenanceMode && UIApplication.shared.mainAppWindow?.rootViewController is NCMainTabBarController
            if main, !isLocked() {
                clear += 1
                // with the lock on, the screen of a returning app can still be about to present it
                if clear >= (NCPreferences().presentPasscode ? 2 : 1) { return true }
            } else {
                clear = 0
                if !main { missing += 1 }
                if missing >= 83 { return false }
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
        return false
    }

    /// One alert at a time: a second message replaces the text of the one on screen.
    static func alert(_ key: String) async {
        var window: UIWindow?
        for _ in 0..<10 where !Task.isCancelled {
            window = UIApplication.shared.mainAppWindow ?? UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first }).first
            if window?.rootViewController != nil { break }
            try? await Task.sleep(for: .milliseconds(300))
        }
        guard !Task.isCancelled, var top = window?.rootViewController else { return }
        let message = TalkLocalizedString(key, comment: "")
        if let shown = shownAlert, shown.presentingViewController != nil || shown.isBeingPresented { shown.message = message; return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let controller = UIAlertController(title: TalkLocalizedString("Meeting", comment: ""), message: message, preferredStyle: .alert)
        controller.addAction(UIAlertAction(title: NSLocalizedString("_ok_", comment: ""), style: .default))
        shownAlert = controller
        top.present(controller, animated: true)
    }
}
