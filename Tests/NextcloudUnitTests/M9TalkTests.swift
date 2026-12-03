// M9 Box: tests of the native Conversas glue that is ours (plan gate, user agent, account bridge).
import XCTest
@testable import Nextcloud

/// Answers every request of the probe from a table; no network.
final class M9StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data)?)?
    nonisolated(unsafe) static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        guard let (status, body) = Self.handler?(request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class M9TalkPlanGateTests: XCTestCase {

    private let base = URL(string: "https://box.example.test")!
    private let withSpreed = Data(#"{"ocs":{"data":{"capabilities":{"spreed":{"features":[]},"files":{}}}}}"#.utf8)
    private let withoutSpreed = Data(#"{"ocs":{"data":{"capabilities":{"files":{}}}}}"#.utf8)

    private var session: URLSession!

    override func setUp() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [M9StubURLProtocol.self]
        session = URLSession(configuration: configuration)
        M9StubURLProtocol.requests = []
    }

    /// Server that has the capability and answers `roomStatus` to the room list (nil = network error on it).
    private func server(capabilities: Data? = nil, capabilitiesStatus: Int = 200, roomStatus: Int?) {
        M9StubURLProtocol.handler = { [withSpreed] request in
            if request.url!.path.hasSuffix("/cloud/capabilities") { return (capabilitiesStatus, capabilities ?? withSpreed) }
            return roomStatus.map { ($0, Data("{}".utf8)) }
        }
    }

    private func probe() async -> M9TalkPlanGate.Outcome {
        await M9TalkPlanGate.probe(baseURL: base, authHeader: "Basic dGVzdDp0ZXN0", session: session)
    }

    // MARK: - what the server answers

    func testRoomListOK() async {
        server(roomStatus: 200)
        let outcome = await probe()
        XCTAssertEqual(outcome, .available)
    }

    func testRoomList403IsUnavailable() async {
        server(roomStatus: 403)
        let outcome = await probe()
        XCTAssertEqual(outcome, .unavailable)
    }

    func testRoomList404IsUnavailable() async {
        server(roomStatus: 404)
        let outcome = await probe()
        XCTAssertEqual(outcome, .unavailable)
    }

    func testNetworkErrorOnTheRoomListSaysNothing() async {
        server(roomStatus: nil)
        let outcome = await probe()
        XCTAssertEqual(outcome, .unknown)
    }

    func testNetworkErrorOnCapabilitiesSaysNothing() async {
        M9StubURLProtocol.handler = { _ in nil }
        let outcome = await probe()
        XCTAssertEqual(outcome, .unknown)
    }

    func testServerErrorsSayNothing() async {
        for status in [401, 500, 502, 503] {
            server(roomStatus: status)
            let outcome = await probe()
            XCTAssertEqual(outcome, .unknown, "room \(status)")
        }
        server(capabilitiesStatus: 500, roomStatus: 200)
        let outcome = await probe()
        XCTAssertEqual(outcome, .unknown, "capabilities 500")
    }

    func testServerWithoutTheSpreedCapabilityIsUnavailable() async {
        server(capabilities: withoutSpreed, roomStatus: 200)
        let outcome = await probe()
        XCTAssertEqual(outcome, .unavailable)
        XCTAssertFalse(M9StubURLProtocol.requests.contains { $0.url!.path.contains("/apps/spreed/") }, "no room probe without the capability")
    }

    func testProbeRequestShape() async {
        server(roomStatus: 200)
        _ = await probe()
        let room = M9StubURLProtocol.requests.first { $0.url!.path.hasSuffix("/apps/spreed/api/v4/room") }
        XCTAssertNotNil(room)
        XCTAssertEqual(room?.value(forHTTPHeaderField: "OCS-APIRequest"), "true")
        XCTAssertEqual(room?.value(forHTTPHeaderField: "Authorization"), "Basic dGVzdDp0ZXN0")
        XCTAssertEqual(room?.value(forHTTPHeaderField: "User-Agent"), "Mozilla/5.0 (iOS) Nextcloud-Talk v25.1.0")
    }

    // MARK: - what the gate keeps

    private func makeGate(_ outcomes: [M9TalkPlanGate.Outcome], clock: @escaping () -> Date = Date.init) -> (M9TalkPlanGate, UserDefaults, Counter) {
        let suite = "m9talk.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let counter = Counter()
        let gate = M9TalkPlanGate(defaults: defaults, now: clock) { account in
            counter.calls.append(account)
            return outcomes[min(counter.calls.count, outcomes.count) - 1]
        }
        return (gate, defaults, counter)
    }

    final class Counter: @unchecked Sendable { var calls: [String] = [] }

    func testNewAccountShowsNothingUntilTheFirstProbe() async {
        let (gate, _, _) = makeGate([.available])
        XCTAssertFalse(gate.isAvailable(account: "a"))
        XCTAssertFalse(gate.isKnownUnavailable(account: "a"), "unknown is not 'unavailable' (incoming call before the first probe)")
        XCTAssertTrue(gate.isStale(account: "a"))
        let available = await gate.refresh(account: "a")
        XCTAssertTrue(available)
        XCTAssertTrue(gate.isAvailable(account: "a"))
    }

    func testUnavailableIsStored() async {
        let (gate, _, _) = makeGate([.unavailable])
        let available = await gate.refresh(account: "a")
        XCTAssertFalse(available)
        XCTAssertTrue(gate.isKnownUnavailable(account: "a"))
        XCTAssertFalse(gate.isAvailable(account: "a"))
    }

    func testNoNetworkKeepsTheLastResult() async {
        let (gate, _, _) = makeGate([.available, .unknown])
        _ = await gate.refresh(account: "a")
        let still = await gate.refresh(account: "a")
        XCTAssertTrue(still)
        XCTAssertTrue(gate.isAvailable(account: "a"))
    }

    func testNoNetworkOnAFreshAccountStaysHidden() async {
        let (gate, _, _) = makeGate([.unknown])
        let available = await gate.refresh(account: "a")
        XCTAssertFalse(available)
        XCTAssertTrue(gate.isStale(account: "a"), "still needs a first probe")
    }

    func testResultExpiresAfter24Hours() async {
        var now = Date(timeIntervalSince1970: 1_000_000)
        let (gate, _, counter) = makeGate([.available, .unavailable], clock: { now })
        _ = await gate.refresh(account: "a")
        XCTAssertFalse(gate.isStale(account: "a"))
        now.addTimeInterval(24 * 3600 - 1)
        XCTAssertFalse(gate.isStale(account: "a"))
        let kept = await gate.ensure(account: "a")
        XCTAssertTrue(kept)
        XCTAssertEqual(counter.calls.count, 1, "fresh result: no new probe")

        now.addTimeInterval(2)
        XCTAssertTrue(gate.isStale(account: "a"))
        XCTAssertTrue(gate.isAvailable(account: "a"), "expired result still serves while it renews (offline keeps it)")
        let renewed = await gate.refresh(account: "a")
        XCTAssertFalse(renewed, "the renewed probe says the plan lost Conversas")
        XCTAssertEqual(counter.calls.count, 2)
    }

    func testAccountsAreIndependent() async {
        let suite = "m9talk.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let gate = M9TalkPlanGate(defaults: defaults) { $0 == "full" ? .available : .unavailable }
        _ = await gate.refresh(account: "full")
        _ = await gate.refresh(account: "basic")
        XCTAssertTrue(gate.isAvailable(account: "full"))
        XCTAssertFalse(gate.isAvailable(account: "basic"))
        gate.forget(account: "full")
        XCTAssertFalse(gate.isAvailable(account: "full"))
        XCTAssertTrue(gate.isKnownUnavailable(account: "basic"), "forgetting one account leaves the other")
    }

    func testEnsureWaitsForTheFirstProbe() async {
        let (gate, _, counter) = makeGate([.available])
        let result = await gate.ensure(account: "a")
        XCTAssertTrue(result)
        XCTAssertEqual(counter.calls, ["a"])
    }

    func testChangeIsAnnounced() async {
        let (gate, _, _) = makeGate([.available, .available, .unavailable])
        let exp = expectation(description: "didChange twice (first result, then the loss)")
        exp.expectedFulfillmentCount = 2
        let token = NotificationCenter.default.addObserver(forName: M9TalkPlanGate.didChange, object: nil, queue: nil) { _ in exp.fulfill() }
        _ = await gate.refresh(account: "a")
        _ = await gate.refresh(account: "a") // same answer: no announcement
        _ = await gate.refresh(account: "a")
        await fulfillment(of: [exp], timeout: 2)
        NotificationCenter.default.removeObserver(token)
    }

    // MARK: - user agent

    func testUserAgentIsTheTalkOneWithTheUpstreamVersion() {
        XCTAssertEqual(M9TalkUserAgent.value, "Mozilla/5.0 (iOS) Nextcloud-Talk v25.1.0")
        XCTAssertEqual(NCAppBranding.userAgent(), M9TalkUserAgent.value, "the Talk code sends it, never the app version")
        XCTAssertFalse(M9TalkUserAgent.value.contains(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"))
    }
}

/// The Conversas data of one account goes away with the account in the app; the other accounts keep theirs.
final class M9TalkAccountBridgeTests: XCTestCase {

    private let server = "https://m9test.invalid"
    private let database = NCDatabaseManager.sharedInstance()
    private let keychain = NCKeyChainController.sharedInstance()

    func testRemovingAnAccountDropsOnlyItsData() {
        _ = NCSettingsController.sharedInstance()
        let activeBefore = database.activeAccount().accountId
        let idA = database.accountId(forUser: "m9test-a", inServer: server)
        let idB = database.accountId(forUser: "m9test-b", inServer: server)
        addTeardownBlock { [database] in
            M9TalkAccountBridge.removeTalkData(forAccountId: idA)
            M9TalkAccountBridge.removeTalkData(forAccountId: idB)
            if database.talkAccount(forAccountId: activeBefore) != nil { database.setActiveAccountWithAccountId(activeBefore) }
        }
        for (user, id) in [("m9test-a", idA), ("m9test-b", idB)] {
            database.createAccount(forUser: user, inServer: server)
            keychain.setToken("token-\(user)", forAccountId: id)
            keychain.setPushNotificationPrivateKey(Data("private-\(user)".utf8), forAccountId: id)
            keychain.setPushNotificationPublicKey(Data("public-\(user)".utf8), forAccountId: id)
        }
        XCTAssertNotNil(database.talkAccount(forAccountId: idA))
        XCTAssertNotNil(database.talkAccount(forAccountId: idB))

        M9TalkAccountBridge.removeTalkData(forUser: "m9test-a", inServer: server + "/") // trailing slash as the app stores it

        XCTAssertNil(database.talkAccount(forAccountId: idA), "row gone")
        XCTAssertNil(keychain.token(forAccountId: idA), "credential gone")
        XCTAssertNil(keychain.pushNotificationPrivateKey(forAccountId: idA), "push key gone")
        XCTAssertNil(keychain.pushNotificationPublicKey(forAccountId: idA), "push key gone")

        XCTAssertNotNil(database.talkAccount(forAccountId: idB), "other account untouched")
        XCTAssertEqual(keychain.token(forAccountId: idB), "token-m9test-b")
        XCTAssertNotNil(keychain.pushNotificationPrivateKey(forAccountId: idB))
    }

    func testRemovingAnAccountThatNeverOpenedConversasIsHarmless() {
        M9TalkAccountBridge.removeTalkData(forUser: "m9test-never", inServer: server)
        XCTAssertNil(keychain.token(forAccountId: database.accountId(forUser: "m9test-never", inServer: server)))
    }

    func testKeychainServiceIsOwnedByConversas() {
        // the Talk items live under their own service, so they never mix with the app credentials (NCPreferences)
        let id = database.accountId(forUser: "m9test-svc", inServer: server)
        keychain.setToken("x", forAccountId: id)
        addTeardownBlock { [keychain] in keychain.removeItems(forAccountId: id) }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "") + ".conversas",
                                    kSecAttrAccount as String: "ncToken-\(id)",
                                    kSecReturnData as String: true]
        var item: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &item), errSecSuccess)
    }
}
