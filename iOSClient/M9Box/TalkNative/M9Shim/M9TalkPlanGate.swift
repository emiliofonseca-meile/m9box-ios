import Foundation

/// M9: per-account plan gate of the native Conversas (design 03/12, section 1).
/// The Basic plan has no Conversas: the server (m9plan) answers 403/404 to the Talk API. The app shows Conversas for
/// an account only when the server has the `spreed` capability AND `GET /ocs/v2.php/apps/spreed/api/v4/room` is not
/// 403/404. The result is stored per account, valid for 24 h and renewed in the background; without network the last
/// known result stays; a new account has no result and shows nothing until its first probe finishes.
final class M9TalkPlanGate: @unchecked Sendable {

    enum Outcome: Equatable {
        case available
        case unavailable
        /// network error, timeout, 401, 5xx... says nothing about the plan, the last result stays.
        case unknown
    }

    typealias Probe = @Sendable (_ account: String) async -> Outcome

    static let validity: TimeInterval = 24 * 60 * 60
    static let didChange = Notification.Name("m9TalkPlanGateDidChange")
    // M9: group defaults, so the Notification Service Extension reads the same result (push of an account without Conversas)
    static let shared = M9TalkPlanGate(defaults: M9TalkPush.sharedDefaults(group: NCBrandOptions.shared.capabilitiesGroup), probe: { account in
        guard let credentials = M9BoxSyncCredentials(account: account) else { return .unknown }
        return await M9TalkPlanGate.probe(baseURL: credentials.baseURL, authHeader: credentials.authHeader)
    })

    private let defaults: UserDefaults
    private let probe: Probe
    private let now: () -> Date
    private let lock = NSLock()
    private var inFlight: [String: Task<Outcome, Never>] = [:]

    init(defaults: UserDefaults, now: @escaping () -> Date = Date.init, probe: @escaping Probe) {
        self.defaults = defaults
        self.now = now
        self.probe = probe
    }

    // MARK: - Stored result (one per account)

    private func key(_ account: String) -> String { M9TalkPush.gateKey(account) }

    private func entry(_ account: String) -> (available: Bool, checkedAt: Date)? {
        guard let dictionary = defaults.dictionary(forKey: key(account)),
              let available = dictionary["available"] as? Bool,
              let seconds = dictionary["checkedAt"] as? Double else { return nil }
        return (available, Date(timeIntervalSince1970: seconds))
    }

    private func store(_ account: String, available: Bool) {
        defaults.set(["available": available, "checkedAt": now().timeIntervalSince1970], forKey: key(account))
    }

    /// Strict: Conversas shows only with a stored "available" (a new account waits for its first probe).
    func isAvailable(account: String) -> Bool { entry(account)?.available ?? false }

    /// Lenient, for what must not be lost while nothing is known yet (an incoming call push before the first probe).
    func isKnownUnavailable(account: String) -> Bool { entry(account).map { !$0.available } ?? false }

    func isStale(account: String) -> Bool {
        guard let entry = entry(account) else { return true }
        return now().timeIntervalSince(entry.checkedAt) >= Self.validity || entry.checkedAt > now()
    }

    /// Also drops the probe in flight: its answer, when it lands, belongs to an account that no longer exists.
    func forget(account: String) {
        lock.lock(); inFlight[account]?.cancel(); inFlight[account] = nil; lock.unlock()
        defaults.removeObject(forKey: key(account))
    }

    // MARK: - Probe

    /// Runs the probe (one at a time per account) and stores the answer. `.unknown` keeps the last result.
    @discardableResult
    func refresh(account: String) async -> Bool {
        lock.lock()
        let task: Task<Outcome, Never>
        if let running = inFlight[account] {
            task = running
        } else {
            let before = entry(account)?.available
            task = Task { [probe] in
                let outcome = await probe(account)
                // M9: store only while still registered (`forget` removes it); the lock is taken after the registration
                self.lock.lock()
                let alive = self.inFlight[account] != nil
                self.inFlight[account] = nil
                if alive {
                    switch outcome {
                    case .available: self.store(account, available: true)
                    case .unavailable: self.store(account, available: false)
                    case .unknown: break
                    }
                }
                self.lock.unlock()
                if alive, outcome != .unknown, before != (outcome == .available) {
                    NotificationCenter.default.post(name: Self.didChange, object: nil, userInfo: ["account": account])
                }
                return outcome
            }
            inFlight[account] = task
        }
        lock.unlock()
        _ = await task.value
        return isAvailable(account: account)
    }

    /// Background renewal: nothing waits for it.
    func refreshIfStale(account: String) {
        guard !account.isEmpty, isStale(account: account) else { return }
        Task { await refresh(account: account) }
    }

    /// For the entry points that must decide now (links, deep links): the stored result when there is one (renewing it
    /// in the background if it is old), otherwise waits for the first probe.
    func ensure(account: String) async -> Bool {
        if entry(account) != nil {
            refreshIfStale(account: account)
            return isAvailable(account: account)
        }
        return await refresh(account: account)
    }

    // MARK: - Server

    /// Capability `spreed` present and the room list not refused by the plan.
    static func probe(baseURL: URL, authHeader: String, session: URLSession = M9TalkPush.isolatedSession) async -> Outcome {
        func get(_ path: String) async -> (status: Int, body: Data)? {
            guard let url = URL(string: baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else { return nil }
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.setValue("true", forHTTPHeaderField: "OCS-APIRequest")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue(authHeader, forHTTPHeaderField: "Authorization")
            request.setValue(M9TalkUserAgent.value, forHTTPHeaderField: "User-Agent")
            guard let (body, response) = try? await session.data(for: request),
                  let status = (response as? HTTPURLResponse)?.statusCode else { return nil }
            return (status, body)
        }

        guard let capabilities = await get("/ocs/v2.php/cloud/capabilities?format=json"), capabilities.status == 200 else { return .unknown }
        let hasSpreed = ((((try? JSONSerialization.jsonObject(with: capabilities.body)) as? [String: Any])?["ocs"] as? [String: Any])?["data"] as? [String: Any])
            .flatMap { $0["capabilities"] as? [String: Any] }?["spreed"] != nil
        guard hasSpreed else { return .unavailable }

        guard let rooms = await get("/ocs/v2.php/apps/spreed/api/v4/room?format=json") else { return .unknown }
        return outcome(roomStatus: rooms.status)
    }

    static func outcome(roomStatus: Int) -> Outcome {
        switch roomStatus {
        case 200..<300: return .available
        case 403, 404: return .unavailable
        default: return .unknown
        }
    }
}
