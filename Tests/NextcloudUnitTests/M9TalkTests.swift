// M9 Box: tests of the native Conversas glue that is ours (plan gate, user agent, account bridge).
import XCTest
import PushKit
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

    func testForgetDuringAProbeKeepsTheAnswerOut() async {
        let suite = "m9talk.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let gate = M9TalkPlanGate(defaults: defaults) { _ in
            try? await Task.sleep(nanoseconds: 300_000_000)
            return .available
        }
        async let result = gate.refresh(account: "gone")
        try? await Task.sleep(nanoseconds: 50_000_000)
        gate.forget(account: "gone")
        _ = await result
        XCTAssertFalse(gate.isAvailable(account: "gone"))
        XCTAssertNil(defaults.dictionary(forKey: M9TalkPush.gateKey("gone")), "a probe that lands after the removal stores nothing")
    }

    @MainActor
    func testHostIsNotPresentedWithoutAScreenAndTheTalkNeverTakesTheNotificationDelegate() {
        XCTAssertNil(M9TalkNativeHost.presented, "nothing was presented")
        let delegate = UNUserNotificationCenter.current().delegate
        _ = NCNotificationController.sharedInstance()
        XCTAssertTrue(UNUserNotificationCenter.current().delegate === delegate, "the host app keeps the delegate")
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

    /// The Talk shares URLCache/SDImageCache between accounts: switching or removing an account clears them.
    func testSwitchingAndRemovingAnAccountClearTheSharedCaches() {
        _ = NCSettingsController.sharedInstance()
        let activeBefore = database.activeAccount().accountId
        let original = M9TalkAccountBridge.clearSharedCaches
        var cleared = 0
        M9TalkAccountBridge.clearSharedCaches = { cleared += 1 }
        let hostA = "m9sw-a \(server)", hostB = "m9sw-b \(server)"
        let idA = database.accountId(forUser: "m9sw-a", inServer: server)
        let idB = database.accountId(forUser: "m9sw-b", inServer: server)
        for (host, user) in [(hostA, "m9sw-a"), (hostB, "m9sw-b")] {
            NCSession.shared.appendSession(account: host, urlBase: server, user: user, userId: user)
            NCPreferences().setPassword(account: host, password: "pw-\(user)")
        }
        addTeardownBlock { [database] in
            M9TalkAccountBridge.clearSharedCaches = original
            M9TalkAccountBridge.removeTalkData(forAccountId: idA)
            M9TalkAccountBridge.removeTalkData(forAccountId: idB)
            NCSession.shared.removeSession(account: hostA)
            NCSession.shared.removeSession(account: hostB)
            NCPreferences().setPassword(account: hostA, password: nil)
            NCPreferences().setPassword(account: hostB, password: nil)
            if database.talkAccount(forAccountId: activeBefore) != nil { database.setActiveAccountWithAccountId(activeBefore) }
        }
        // the Talk may hold other accounts of the test run: start from A being the only one that matters
        _ = M9TalkAccountBridge.prepare(hostAccount: hostA)
        let afterA = cleared
        _ = M9TalkAccountBridge.prepare(hostAccount: hostA)
        XCTAssertEqual(cleared, afterA, "same account again: nothing to clear")
        _ = M9TalkAccountBridge.prepare(hostAccount: hostB)
        XCTAssertGreaterThan(cleared, afterA, "A -> B clears the shared caches")
        let afterSwitch = cleared
        M9TalkAccountBridge.removeTalkData(forAccountId: idB)
        XCTAssertGreaterThan(cleared, afterSwitch, "removal clears them too")
    }

    /// The open Conversas belongs to one account. Switching the app to another account (tap on a Files or Calendar
    /// push of B) closes it without preparing B under it, unless a call or picker is over it. Removing that account
    /// (also on 401 and remote wipe) closes it, call included, before the account's Talk data goes.
    @MainActor
    func testSwitchingOrRemovingTheAccountOfTheOpenConversasClosesIt() async throws {
        _ = NCSettingsController.sharedInstance()
        let activeBefore = database.activeAccount().accountId
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        let hostA = "m9close-a \(server)", hostB = "m9close-b \(server)"
        let idA = database.accountId(forUser: "m9close-a", inServer: server)
        let idB = database.accountId(forUser: "m9close-b", inServer: server)
        for (host, user) in [(hostA, "m9close-a"), (hostB, "m9close-b")] {
            NCSession.shared.appendSession(account: host, urlBase: server, user: user, userId: user)
            NCPreferences().setPassword(account: host, password: "pw-\(user)")
        }
        // B has Conversas (stored result): closing must not depend on B's plan
        let gate = M9TalkPush.sharedDefaults(group: NCBrandOptions.shared.capabilitiesGroup)
        gate.set(["available": true, "checkedAt": Date().timeIntervalSince1970], forKey: M9TalkPush.gateKey(hostB))
        defer {
            window.isHidden = true
            M9TalkNativeHost.host = nil
            M9TalkAccountBridge.forgetHostAccount()
            M9TalkPlanGate.shared.forget(account: hostB)
            M9TalkAccountBridge.removeTalkData(forAccountId: idA)
            M9TalkAccountBridge.removeTalkData(forAccountId: idB)
            for host in [hostA, hostB] {
                NCSession.shared.removeSession(account: host)
                NCPreferences().setPassword(account: host, password: nil)
            }
            if database.talkAccount(forAccountId: activeBefore) != nil { database.setActiveAccountWithAccountId(activeBefore) }
        }

        func present(_ viewController: UIViewController, over presenter: UIViewController) async {
            viewController.modalPresentationStyle = .fullScreen
            await withCheckedContinuation { done in presenter.present(viewController, animated: false) { done.resume() } }
        }
        func openConversas(_ account: String) async -> UIViewController {
            if root.presentedViewController != nil {
                await withCheckedContinuation { done in root.dismiss(animated: false) { done.resume() } }
            }
            XCTAssertNotNil(M9TalkAccountBridge.prepare(hostAccount: account))
            let chat = UIViewController()
            await present(chat, over: root)
            M9TalkNativeHost.host = chat
            XCTAssertNotNil(M9TalkNativeHost.presented, "Conversas of \(account) on screen")
            return chat
        }
        func isClosed() async -> Bool {
            var tries = 0
            while M9TalkNativeHost.presented != nil, tries < 40 { try? await Task.sleep(for: .milliseconds(50)); tries += 1 }
            return M9TalkNativeHost.presented == nil
        }

        // switch with a call (WebView) over the chat of A: the call is not dropped, A keeps its host and data
        let chatA = await openConversas(hostA)
        await present(UIViewController(), over: chatA)
        M9TalkAccountBridge.hostAccountDidChange(to: hostB)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertNotNil(M9TalkNativeHost.presented, "a call over A's chat keeps it open")
        XCTAssertNotNil(chatA.presentedViewController, "the call stays")
        XCTAssertEqual(M9TalkAccountBridge.hostAccount, hostA)

        // plain switch: A's chat closes, nothing of B is prepared under it
        _ = await openConversas(hostA)
        M9TalkAccountBridge.hostAccountDidChange(to: hostB)
        let closedOnSwitch = await isClosed()
        XCTAssertTrue(closedOnSwitch, "switching to B closes A's Conversas")
        XCTAssertEqual(M9TalkAccountBridge.hostAccount, hostA, "as with the close button: an upload of A's chat still goes to A")
        XCTAssertNotNil(database.talkAccount(forAccountId: idA), "A is still an app account: its Talk data stays until another account opens Conversas")

        // removal: only the account of the open Conversas closes it, a call over it included
        let chatA2 = await openConversas(hostA)
        await present(UIViewController(), over: chatA2)
        await NCAccount().deleteAccount(hostB)
        XCTAssertNotNil(M9TalkNativeHost.presented, "removing another account leaves A's Conversas open")
        await NCAccount().deleteAccount(hostA)
        let closedOnRemoval = await isClosed()
        XCTAssertTrue(closedOnRemoval, "removing A closes its Conversas")
        try? await Task.sleep(for: .milliseconds(300)) // the dismissal itself ends after presented turns nil
        XCTAssertNil(root.presentedViewController, "and the call over it")
        XCTAssertEqual(M9TalkAccountBridge.hostAccount, "")
    }

    func testCallPushNeverSwitchesTheTalkUnderAnOpenChatOfAnotherAccount() {
        XCTAssertTrue(M9TalkAccountBridge.isOtherAccountPresented("b", presented: true, hostAccount: "a"))
        XCTAssertFalse(M9TalkAccountBridge.isOtherAccountPresented("a", presented: true, hostAccount: "a"), "same account")
        XCTAssertFalse(M9TalkAccountBridge.isOtherAccountPresented("b", presented: false, hostAccount: "a"), "nothing open")
        XCTAssertFalse(M9TalkAccountBridge.isOtherAccountPresented("b", presented: true, hostAccount: ""), "host already closed")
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

// MARK: - Conversas push (design 03/12, section 4)

/// Payloads in the real format: spreed `Notifier.php` (push subject "{user} in {call}\n{message}") through the
/// notifications app `Push.php` (nid, app, subject, type, id; delete variants without `app`).
final class M9TalkPushTests: XCTestCase {

    private let group: [String: Any] = ["nid": 42, "app": "spreed", "subject": "Ana in Equipe de projetos\nOi pessoal", "type": "chat", "id": "abc123xy"]
    private let privateChat: [String: Any] = ["nid": 43, "app": "spreed", "subject": "Ana\nOi", "type": "chat", "id": "priv4567"]
    private let sensitive: [String: Any] = ["nid": 44, "app": "spreed", "subject": "Private conversation\nNew message", "type": "chat", "id": "sens8901"]
    private let call: [String: Any] = ["nid": 45, "app": "spreed", "subject": "Ana is calling you", "type": "call", "id": "abc123xy"]

    private func message(_ json: [String: Any]) -> M9TalkPush.Message {
        guard case .talk(let message) = M9TalkPush.parse(json) else { fatalError("not a talk push") }
        return message
    }

    func testParsesChatCallAndNonTalk() {
        XCTAssertEqual(message(group), M9TalkPush.Message(nid: 42, token: "abc123xy", type: "chat", headline: "Ana in Equipe de projetos", text: "Oi pessoal"))
        XCTAssertEqual(message(call).headline, "")
        XCTAssertEqual(message(call).text, "Ana is calling you")
        XCTAssertEqual(M9TalkPush.parse(["nid": 5, "app": "files_sharing", "subject": "x", "type": "share", "id": "1"]), .other)
        // nid may come as a string
        XCTAssertEqual(message(["nid": "46", "app": "spreed", "subject": "A\nB", "type": "chat", "id": "t"]).nid, 46)
    }

    func testParsesDeleteVariants() {
        XCTAssertEqual(M9TalkPush.parse(["nid": 42, "delete": true]), .delete(nid: 42))
        XCTAssertEqual(M9TalkPush.parse(["delete-all": true]), .deleteAll)
        XCTAssertEqual(M9TalkPush.parse(["delete-multiple": true, "nids": [1, 2, 3]]), .deleteMultiple(nids: [1, 2, 3]))
    }

    func testChatIsPresentedWithConversationTitleAndGroupedByAccountAndConversation() {
        let content = UNMutableNotificationContent()
        content.userInfo = ["subject": "ENCRYPTED"]
        M9TalkPush.present(message(group), account: "ana@box1", names: ("Equipe de projetos", "Ana"), into: content)
        XCTAssertEqual(content.title, "Equipe de projetos")
        XCTAssertEqual(content.body, "Ana: Oi pessoal")
        XCTAssertEqual(content.categoryIdentifier, M9TalkPush.categoryChat)
        XCTAssertEqual(content.threadIdentifier, "m9talk|ana@box1|abc123xy")
        XCTAssertEqual(content.userInfo["subject"] as? String, "ENCRYPTED", "original keys stay")
        XCTAssertEqual(content.userInfo[M9TalkPush.keyAccount] as? String, "ana@box1")
        XCTAssertEqual(content.userInfo[M9TalkPush.keyToken] as? String, "abc123xy")
        XCTAssertEqual(content.userInfo[M9TalkPush.keyNid] as? Int, 42)

        // same conversation token on another account never shares the thread
        let other = UNMutableNotificationContent()
        M9TalkPush.present(message(group), account: "bia@box2", into: other)
        XCTAssertNotEqual(other.threadIdentifier, content.threadIdentifier)
    }

    func testPrivateChatDoesNotRepeatTheSenderAndFallsBackToTheSubjectLines() {
        let content = UNMutableNotificationContent()
        M9TalkPush.present(message(privateChat), account: "a", names: ("Ana", "Ana"), into: content)
        XCTAssertEqual(content.title, "Ana")
        XCTAssertEqual(content.body, "Oi")

        // without the server names (timeout): the first subject line is the title
        let fallback = UNMutableNotificationContent()
        M9TalkPush.present(message(group), account: "a", into: fallback)
        XCTAssertEqual(fallback.title, "Ana in Equipe de projetos")
        XCTAssertEqual(fallback.body, "Oi pessoal")

        // sensitive conversation: no names, no preview, whatever the server sent
        let hidden = UNMutableNotificationContent()
        M9TalkPush.present(message(sensitive), account: "a", into: hidden)
        XCTAssertEqual(hidden.title, "Private conversation")
        XCTAssertEqual(hidden.body, "New message")
    }

    func testCallAndSingleLineSubjectsGetBrandTitleAndNoReplyActions() {
        let content = UNMutableNotificationContent()
        M9TalkPush.present(message(call), account: "a", into: content)
        XCTAssertEqual(content.title, M9TalkPush.fallbackTitle)
        XCTAssertEqual(content.body, "Ana is calling you")
        XCTAssertEqual(content.categoryIdentifier, "")
        for text in [content.title, content.body] {
            XCTAssertFalse(text.contains("Nextcloud") || text.contains("Talk") || text.contains("📞") || text.contains("💬"))
        }
    }

    func testRichNamesFromTheServerNotification() {
        let names = M9TalkPush.richNames(fromNotification: ["subjectRichParameters": ["user": ["type": "user", "id": "ana", "name": "Ana"], "call": ["type": "call", "name": "Equipe"]]])
        XCTAssertEqual(names.conversation, "Equipe")
        XCTAssertEqual(names.sender, "Ana")
        XCTAssertNil(M9TalkPush.richNames(fromNotification: [:]).conversation)
        // sensitive conversation has no rich parameters
        XCTAssertNil(M9TalkPush.richNames(fromNotification: ["subjectRichParameters": [String: Any]()]).conversation)
    }

    func testSilenceEmptiesTheContent() {
        let content = UNMutableNotificationContent()
        M9TalkPush.present(message(group), account: "a", into: content)
        M9TalkPush.silence(content)
        XCTAssertEqual([content.title, content.body, content.categoryIdentifier, content.threadIdentifier], ["", "", "", ""])
        XCTAssertNil(content.sound)
    }

    func testDeleteRemovesOnlyThisAccountsNotifications() {
        func item(_ id: String, _ account: String?, _ nid: Int) -> (id: String, userInfo: [AnyHashable: Any]) {
            var info: [AnyHashable: Any] = [M9TalkPush.keyNid: nid]
            if let account { info[M9TalkPush.keyAccount] = account }
            return (id, info)
        }
        let delivered = [item("a1", "a", 1), item("a2", "a", 2), item("b1", "b", 1), item("legacy", nil, 1)]
        XCTAssertEqual(M9TalkPush.identifiersToRemove(for: .delete(nid: 1), account: "a", delivered: delivered), ["a1"])
        XCTAssertEqual(M9TalkPush.identifiersToRemove(for: .deleteMultiple(nids: [1, 2]), account: "a", delivered: delivered), ["a1", "a2"])
        XCTAssertEqual(M9TalkPush.identifiersToRemove(for: .deleteAll, account: "a", delivered: delivered), ["a1", "a2", "legacy"], "delete-all is all of that account plus what is not Conversas, never another account's Conversas")
        XCTAssertEqual(M9TalkPush.identifiersToRemove(for: .other, account: "a", delivered: delivered), [])
    }

    func testOpenChatSuppressesOnlyItsOwnNotification() {
        let info: [AnyHashable: Any] = [M9TalkPush.keyAccount: "a", M9TalkPush.keyToken: "abc123xy"]
        XCTAssertTrue(M9TalkPush.shouldSuppress(userInfo: info, openAccount: "a", openToken: "abc123xy"))
        XCTAssertFalse(M9TalkPush.shouldSuppress(userInfo: info, openAccount: "b", openToken: "abc123xy"), "same token, other account")
        XCTAssertFalse(M9TalkPush.shouldSuppress(userInfo: info, openAccount: "a", openToken: "other"))
        XCTAssertFalse(M9TalkPush.shouldSuppress(userInfo: info, openAccount: "a", openToken: nil))
        XCTAssertFalse(M9TalkPush.shouldSuppress(userInfo: [:], openAccount: "a", openToken: "abc123xy"))
    }

    func testPlanGateIsSharedThroughTheGroupAndAccountWithoutConversasIsKnown() {
        let name = "m9.test.\(UUID().uuidString)"
        UserDefaults.standard.set(["available": false, "checkedAt": 1.0], forKey: M9TalkPush.gateKey("basic@box"))
        UserDefaults.standard.set(["available": true, "checkedAt": 1.0], forKey: M9TalkPush.gateKey("full@box"))
        addTeardownBlock {
            UserDefaults.standard.removeObject(forKey: M9TalkPush.gateKey("basic@box"))
            UserDefaults.standard.removeObject(forKey: M9TalkPush.gateKey("full@box"))
            UserDefaults.standard.removePersistentDomain(forName: name)
        }
        let shared = M9TalkPush.sharedDefaults(group: name)
        XCTAssertFalse(M9TalkPush.isAvailable(account: "basic@box", defaults: shared), "result of the previous build is copied")
        XCTAssertTrue(M9TalkPush.isAvailable(account: "full@box", defaults: shared))
        XCTAssertFalse(M9TalkPush.isAvailable(account: "new@box", defaults: shared), "nothing known yet: no content")
        // the gate itself writes where the NSE reads
        let gate = M9TalkPlanGate(defaults: shared, probe: { _ in .unavailable })
        let done = expectation(description: "probe")
        Task { await gate.refresh(account: "later@box"); done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertFalse(M9TalkPush.isAvailable(account: "later@box", defaults: shared))
    }

    /// NSE decision for a spreed push: no result (never probed), Basic (403/404) and Full (available) accounts.
    func testNSEShowsOnlyANeutralNotificationWithoutAnAvailableResult() {
        let name = "m9.test.\(UUID().uuidString)"
        let shared = UserDefaults(suiteName: name)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        shared.set(["available": false, "checkedAt": 1.0], forKey: M9TalkPush.gateKey("basic@box"))
        shared.set(["available": true, "checkedAt": 1.0], forKey: M9TalkPush.gateKey("full@box"))
        func shown(_ account: String) -> UNMutableNotificationContent {
            let content = UNMutableNotificationContent()
            if M9TalkPush.isAvailable(account: account, defaults: shared) {
                M9TalkPush.present(message(group), account: account, names: ("Secret room", "Ana"), into: content)
            } else {
                M9TalkPush.neutral(content, account: account) // what NotificationService.showTalk does
            }
            return content
        }
        for account in ["new@box", "basic@box"] {
            let c = shown(account)
            XCTAssertEqual(c.title, "M9 Box")
            XCTAssertFalse(c.body.isEmpty, "never an empty banner")
            XCTAssertFalse(c.body.contains("Secret") || c.body.contains("Ana") || c.title.contains("Secret"), account)
            XCTAssertEqual([c.categoryIdentifier, c.threadIdentifier], ["", ""], "no reply actions, no grouping by conversation")
            XCTAssertEqual(c.userInfo[M9TalkPush.keyToken] as? String, "", "no token to tap into")
            XCTAssertEqual(c.userInfo[M9TalkPush.keyAccount] as? String, account, "the tap is consumed by the Conversas handler")
        }
        let full = shown("full@box")
        XCTAssertEqual(full.title, "Secret room")
        XCTAssertTrue(full.body.contains("Ana"))
    }

    /// The whole NSE path on a real push: encrypt with the account's public key, decrypt with the app code, parse, present.
    func testRealEncryptedPushGoesThroughDecryptParseAndPresent() throws {
        let pair = try XCTUnwrap(NCPushNotificationEncryption.shared().generatePushNotificationsKeyPair())
        let pem = try XCTUnwrap(String(data: pair.publicKey, encoding: .utf8))
        let der = try XCTUnwrap(Data(base64Encoded: pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()))
        let key = try XCTUnwrap(SecKeyCreateWithData(der.dropFirst(24) as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil))
        let plain = try JSONSerialization.data(withJSONObject: group)
        let cipher = try XCTUnwrap(SecKeyCreateEncryptedData(key, .rsaEncryptionOAEPSHA1, plain as CFData, nil)) as Data
        let decrypted = try XCTUnwrap(NCPushNotificationEncryption.shared().decryptPushNotification(cipher.base64EncodedString(), withDevicePrivateKey: pair.privateKey))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(decrypted.utf8)) as? [String: Any])
        let content = UNMutableNotificationContent()
        M9TalkPush.present(message(json), account: "ana@box1", into: content)
        XCTAssertEqual(content.title, "Ana in Equipe de projetos")
        XCTAssertEqual(content.threadIdentifier, "m9talk|ana@box1|abc123xy")
    }
}

final class M9TalkPushActionsTests: XCTestCase {

    private let base = URL(string: "https://box.example.test")!

    func testReplyIsAFormPostToTheConversationWithTheTalkUserAgent() throws {
        let request = try XCTUnwrap(M9TalkPushActions.request(.reply("a&b=c +ç"), baseURL: base, authHeader: "Basic QUJD", token: "abc123xy"))
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://box.example.test/ocs/v2.php/apps/spreed/api/v1/chat/abc123xy")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic QUJD")
        XCTAssertEqual(request.value(forHTTPHeaderField: "OCS-APIRequest"), "true")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), M9TalkUserAgent.value)
        XCTAssertEqual(String(data: try XCTUnwrap(request.httpBody), encoding: .utf8), "message=a%26b%3Dc%20%2B%C3%A7")
    }

    func testMarkReadPostsToReadWithoutBody() throws {
        let request = try XCTUnwrap(M9TalkPushActions.request(.markRead, baseURL: base, authHeader: "Basic QUJD", token: "abc123xy"))
        XCTAssertEqual(request.url?.absoluteString, "https://box.example.test/ocs/v2.php/apps/spreed/api/v1/chat/abc123xy/read")
        XCTAssertNil(request.httpBody)
    }

    func testBadTokenOrEmptyReplyBuildsNothing() {
        XCTAssertNil(M9TalkPushActions.request(.markRead, baseURL: base, authHeader: "x", token: "../../etc"))
        XCTAssertNil(M9TalkPushActions.request(.markRead, baseURL: base, authHeader: "x", token: ""))
        XCTAssertNil(M9TalkPushActions.request(.reply("  \n"), baseURL: base, authHeader: "x", token: "abc"))
    }

    func testCategoryCarriesReplyAndMarkRead() {
        M9TalkPushActions.registerCategories()
        let exp = expectation(description: "categories")
        UNUserNotificationCenter.current().getNotificationCategories { categories in
            let chat = categories.first { $0.identifier == M9TalkPush.categoryChat }
            XCTAssertEqual(chat?.actions.map(\.identifier), [M9TalkPush.actionReply, M9TalkPush.actionRead])
            XCTAssertTrue(chat?.actions.first is UNTextInputNotificationAction)
            exp.fulfill()
        }
        wait(for: [exp], timeout: 5)
    }

    func testNativeCallsAreOffAndTheTalkCookieJarIsPerAccount() {
        XCTAssertFalse(NCBrandOptions.shared.talk_native_calls_enabled)
        let api = NCAPIController.sharedInstance()
        let a = api.getHTTPCookieStorage(forAccountId: "ana@https://box1.example.test")
        let b = api.getHTTPCookieStorage(forAccountId: "bia@https://box2.example.test")
        XCTAssertFalse(a === b)
        XCTAssertTrue(a === api.getHTTPCookieStorage(forAccountId: "ana@https://box1.example.test"))
    }
}

/// Run by tools/push-sim.sh only (it sets M9_PUSH_SIM_OUT): makes real encrypted pushes for the account that is logged in
/// on the simulator, and later checks what the Notification Service Extension left in the notification center.
/// Uses a made-up conversation token: nothing of the account is touched on the server except the notification
/// lookup by a nid that does not exist.
final class M9TalkPushSimTests: XCTestCase {

    private var out: String { ProcessInfo.processInfo.environment["M9_PUSH_SIM_OUT"] ?? "" }
    private let group = "m9sim" + "token1"

    func testGeneratePushes() throws {
        try XCTSkipIf(out.isEmpty)
        let account = try XCTUnwrap(NCManageDatabase.shared.getAllTableAccount().first?.account, "no account logged in")
        let pair = try XCTUnwrap(NCPushNotificationEncryption.shared().generatePushNotificationsKeyPair())
        NCPreferences().setPushNotificationPrivateKey(account: account, data: pair.privateKey)
        let pem = try XCTUnwrap(String(data: pair.publicKey, encoding: .utf8))
        let der = try XCTUnwrap(Data(base64Encoded: pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()))
        let key = try XCTUnwrap(SecKeyCreateWithData(der.dropFirst(24) as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil))

        func write(_ name: String, _ payload: [String: Any]) throws {
            let cipher = try XCTUnwrap(SecKeyCreateEncryptedData(key, .rsaEncryptionOAEPSHA1, try JSONSerialization.data(withJSONObject: payload) as CFData, nil)) as Data
            let apns: [String: Any] = ["aps": ["alert": ["title": "x", "body": "y"], "mutable-content": 1, "sound": "default"],
                                       "subject": cipher.base64EncodedString(), "signature": "x"]
            try JSONSerialization.data(withJSONObject: apns).write(to: URL(fileURLWithPath: out + "/\(name).json"))
        }
        try write("chat", ["nid": 910001, "app": "spreed", "subject": "Ana in Sala de teste\nOi, tudo bem?", "type": "chat", "id": group])
        try write("chat2", ["nid": 910002, "app": "spreed", "subject": "Ana in Sala de teste\nSegunda mensagem", "type": "chat", "id": group])
        try write("delete", ["nid": 910001, "delete": true])
        try write("deletemulti", ["delete-multiple": true, "nids": [910002]])
        try write("deleteall", ["delete-all": true])
        try Data(account.utf8).write(to: URL(fileURLWithPath: out + "/account.txt"))
    }

    func testDeliveredNotifications() throws {
        try XCTSkipIf(out.isEmpty)
        let expected = ProcessInfo.processInfo.environment["M9_PUSH_SIM_EXPECT"] ?? ""
        let account = try XCTUnwrap(NCManageDatabase.shared.getAllTableAccount().first?.account)
        let done = expectation(description: "delivered")
        var summary = ""
        UNUserNotificationCenter.current().getDeliveredNotifications { list in
            let items = list.map { $0.request.content }.filter { $0.userInfo[M9TalkPush.keyToken] as? String == self.group }
            summary = items.map { "title=\($0.title)|body=\($0.body)|thread=\($0.threadIdentifier)|category=\($0.categoryIdentifier)|nid=\($0.userInfo[M9TalkPush.keyNid] ?? "")" }.sorted().joined(separator: "\n")
            if expected == "chat" {
                XCTAssertEqual(items.count, 1)
                XCTAssertEqual(items.first?.title, "Ana in Sala de teste")
                XCTAssertEqual(items.first?.body, "Oi, tudo bem?")
                XCTAssertEqual(items.first?.threadIdentifier, M9TalkPush.threadIdentifier(account: account, token: self.group))
                XCTAssertEqual(items.first?.categoryIdentifier, M9TalkPush.categoryChat)
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        try Data(summary.utf8).write(to: URL(fileURLWithPath: out + "/delivered-\(expected).txt"))
    }
}

final class M9TalkStringsTests: XCTestCase {
    private func table(_ lang: String) -> [String: String] {
        guard let path = Bundle.main.path(forResource: "Talk", ofType: "strings", inDirectory: nil, forLocalization: lang) else { return [:] }
        return (NSDictionary(contentsOfFile: path) as? [String: String]) ?? [:]
    }

    func testNotificationActionsAndLeaveInEveryLanguage() {
        let expected: [String: [String: String]] = [
            "en": ["Leave conversation": "Leave conversation", "Reply": "Reply", "Mark as read": "Mark as read", "Send": "Send"],
            "es": ["Leave conversation": "Abandonar conversación", "Reply": "Responder", "Mark as read": "Marcar como leído", "Send": "Enviar"],
            "pt-BR": ["Leave conversation": "Sair da conversa", "Reply": "Responder", "Mark as read": "Marcar como lida", "Send": "Enviar"],
            "pt-PT": ["Leave conversation": "Sair da conversa", "Reply": "Responder", "Mark as read": "Marcar como lida", "Send": "Enviar"]
        ]
        for (lang, pairs) in expected {
            let t = table(lang)
            XCTAssertFalse(t.isEmpty, "Talk.strings \(lang) loads")
            for (key, value) in pairs { XCTAssertEqual(t[key], value, "\(lang) \(key)") }
        }
    }
}

// MARK: - Phase 4: call push with the native calls key off

private final class M9FakeVoipPayload: PKPushPayload {
    override var dictionaryPayload: [AnyHashable: Any] { ["subject": "not-decryptable", "signature": "x"] }
    override var type: PKPushType { .voIP }
}

@MainActor
final class M9TalkCallsOffTests: XCTestCase {

    func testTheKeyIsOffInThisBuild() {
        XCTAssertFalse(NCBrandOptions.shared.talk_native_calls_enabled)
        XCTAssertTrue(NCBrandOptions.shared.talk_native_enabled)
    }

    // The VoIP push of a call goes the way of the base (M9BoxCallKit, its own CXProvider) and never touches the Talk
    // CallKitManager: the app ends with ONE CXProvider.
    func testVoipPushStaysOnTheBasePathWithOneProvider() {
        let kit = M9BoxCallKit.shared
        for round in 1...3 {
            let done = expectation(description: "completion \(round)")
            kit.pushRegistry(PKPushRegistry(queue: .main), didReceiveIncomingPushWith: M9FakeVoipPayload(), for: .voIP) { done.fulfill() }
            wait(for: [done], timeout: 10)
        }
        XCTAssertEqual(M9BoxCallKit.providersCreated, 1, "one CXProvider of the base class")
        XCTAssertFalse(CallKitManager.created, "the Talk CallKitManager (second CXProvider) was never created")
    }

    func testTapOnACallNotificationOpensTheConversation() {
        let info: [AnyHashable: Any] = [M9TalkPush.keyAccount: "a@h", M9TalkPush.keyToken: "tok123", M9TalkPush.keyType: "call"]
        guard case .room(let token) = M9TalkPushActions.tapTarget(userInfo: info) else { return XCTFail("a call notification must open the chat, never a call page") }
        XCTAssertEqual(token, "tok123")
        var chat = info; chat[M9TalkPush.keyType] = "chat"
        guard case .room = M9TalkPushActions.tapTarget(userInfo: chat) else { return XCTFail("chat must stay a chat") }
        guard case .home = M9TalkPushActions.tapTarget(userInfo: [:]) else { return XCTFail("no token is home") }
    }

    // The call notice with the native calls off: known gate = conversation notice, unknown gate = neutral notice (never
    // silent, no subject), known "no Conversas" = nothing. The tap carries the token as a "call" push, which opens the chat.
    func testCallNoticeFollowsThePlanGate() {
        let suite = UserDefaults(suiteName: "m9.callnotice.\(UUID().uuidString)")!
        let gate = M9TalkPlanGate(defaults: suite) { _ in .unknown }
        let info: [String: Any] = ["account": "a@h", "id": "tok9", "subject": "Segredo da conversa"]
        // unknown gate
        let unknown = M9BoxCallKit.callNoticeRequest(info, gate: gate)
        XCTAssertEqual(unknown?.identifier, "m9call-a@h-tok9")
        XCTAssertEqual(unknown?.content.title, "M9 Box")
        XCTAssertFalse(unknown?.content.body.contains("Segredo") ?? true, "no subject while the gate is unknown")
        XCTAssertEqual(unknown?.content.userInfo[M9TalkPush.keyToken] as? String, "tok9")
        guard case .room(let t1) = M9TalkPushActions.tapTarget(userInfo: unknown?.content.userInfo ?? [:]) else { return XCTFail("tap opens the room") }
        XCTAssertEqual(t1, "tok9")
        // known available
        suite.set(["available": true, "checkedAt": Date().timeIntervalSince1970], forKey: M9TalkPush.gateKey("a@h"))
        let known = M9BoxCallKit.callNoticeRequest(info, gate: gate)
        XCTAssertEqual(known?.identifier, "m9call-a@h-tok9")
        XCTAssertEqual(known?.content.body, "Segredo da conversa")
        XCTAssertEqual(known?.content.userInfo[M9TalkPush.keyType] as? String, "call")
        // known unavailable and no token
        suite.set(["available": false, "checkedAt": Date().timeIntervalSince1970], forKey: M9TalkPush.gateKey("a@h"))
        XCTAssertNil(M9BoxCallKit.callNoticeRequest(info, gate: gate))
        XCTAssertNil(M9BoxCallKit.callNoticeRequest(["account": "b@h"], gate: gate))
        // the removal push names the call by "id" or "objectId": same identifier as the notice
        XCTAssertEqual(M9BoxCallKit.callNoticeToken(["objectId": "tok9"]), "tok9")
        XCTAssertEqual(M9BoxCallKit.callNoticeIdentifier(account: "a@h", token: "tok9"), known?.identifier)
    }

    func testCallLinkIsTheCallRoute() {
        // the Files shortcut and the chat link use the same parse: /call/<token> of the account's server
        let target = M9TalkRoute.Target.call(token: "abc")
        XCTAssertEqual(target.roomToken, "abc")
        XCTAssertNil(M9TalkRoute.Target.home.roomToken)
    }

    func testNSEPresentsACallPushWithItsTypeForTheTap() {
        let message = M9TalkPush.Message(nid: 1, token: "tok123", type: "call", headline: "", text: "Ana is calling you")
        let content = UNMutableNotificationContent()
        M9TalkPush.present(message, account: "a@h", into: content)
        XCTAssertEqual(content.userInfo[M9TalkPush.keyType] as? String, "call")
        XCTAssertEqual(content.categoryIdentifier, "", "a call has no reply or mark-as-read actions")
    }
}

// MARK: - Phase 4: call push with the native calls key ON (one CXProvider: the Talk CallKitManager)

/// Runs alone (its own xcodebuild call, TEST_RUNNER_M9_CALLS_ON_TEST=1): it creates the Talk CallKitManager, which the
/// "key off" tests above require to be absent, and the process-wide counters cannot be reset.
@MainActor
final class M9TalkCallsOnTests: XCTestCase {

    func testVoipPushWithTheKeyOnGoesToTheTalkProviderOnly() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["M9_CALLS_ON_TEST"] == "1", "runs alone, see the class comment")
        let before = M9BoxCallKit.providersCreated
        XCTAssertFalse(CallKitManager.created)
        NCBrandOptions.shared.talk_native_calls_enabled = true
        defer { NCBrandOptions.shared.talk_native_calls_enabled = false }

        let kit = M9BoxCallKit.shared
        kit.start() // key on: CallKitManager.shared owns the ring, M9BoxCallKit's own provider is never made
        for round in 1...2 {
            let done = expectation(description: "completion \(round)")
            kit.pushRegistry(PKPushRegistry(queue: .main), didReceiveIncomingPushWith: M9FakeVoipPayload(), for: .voIP) { done.fulfill() }
            wait(for: [done], timeout: 10)
        }
        XCTAssertEqual(M9BoxCallKit.providersCreated, before, "M9BoxCallKit made no CXProvider with the key on")
        XCTAssertTrue(CallKitManager.created, "the Talk CallKitManager owns the single CXProvider")
    }
}

/// The call screen builds one CallParticipantViewCell per remote participant from its nib. The nib names Swift classes
/// without a module, so each of them needs a fixed ObjC name; a missing one becomes a plain UIView and crashes
/// awakeFromNib the moment the other person joins (TestFlight 1.0.4 (8)).
final class M9CallParticipantCellNibTests: XCTestCase {
    func testTheActivityIndicatorKeepsItsObjCName() {
        XCTAssertEqual(NSClassFromString("MDCActivityIndicator").map(NSStringFromClass), NSStringFromClass(MDCActivityIndicator.self))
    }

    func testTheParticipantCellLoadsFromItsNib() {
        let nib = UINib(nibName: kCallParticipantCellNibName, bundle: Bundle(for: CallParticipantViewCell.self))
        let cell = nib.instantiate(withOwner: nil).compactMap { $0 as? CallParticipantViewCell }.first
        XCTAssertNotNil(cell)
        XCTAssertEqual(cell.map { NSStringFromClass(type(of: $0.activityIndicator as UIView)) }, NSStringFromClass(MDCActivityIndicator.self))
    }
}

/// The answer of a call (CallKit) must find its host account from the Talk account id, and a present that UIKit refuses
/// (it never calls the completion) must end as a failure, not as an answered call with no screen.
@MainActor
final class M9TalkAnswerPathTests: XCTestCase {

    func testReverseMapPicksTheRightAccountOfTwoWithAnEmailUser() {
        let ids = ["acc-a": "ana@box.example.test@https://box.example.test", "acc-b": "bia@mail.example@https://box.example.test"]
        XCTAssertEqual(M9TalkAccountBridge.hostAccount(forTalkAccountId: ids["acc-b"]!, candidates: ["acc-a", "acc-b"], idOf: { ids[$0] }), "acc-b")
        XCTAssertEqual(M9TalkAccountBridge.hostAccount(forTalkAccountId: ids["acc-a"]!, candidates: ["acc-a", "acc-b"], idOf: { ids[$0] }), "acc-a")
    }

    func testReverseMapIsNilForAnUnknownAccount() {
        XCTAssertNil(M9TalkAccountBridge.hostAccount(forTalkAccountId: "nobody@x", candidates: ["acc-a"], idOf: { _ in "other@x" }))
        XCTAssertNil(M9TalkAccountBridge.hostAccount(forTalkAccountId: "x", candidates: [], idOf: { _ in "x" }))
    }

    func testAPresentThatNeverCompletesFailsAfterTheTimeout() {
        let done = expectation(description: "completion")
        var results: [Bool] = []
        M9TalkNativeHost.guarded("test", timeout: 0.2, attempt: { _ in /* UIKit refused: never answers */ }, completion: { ok in results.append(ok); done.fulfill() })
        wait(for: [done], timeout: 3)
        XCTAssertEqual(results, [false])
    }

    func testACompletionAfterTheTimeoutIsIgnoredAndOnlyOneAnswerIsDelivered() {
        let done = expectation(description: "completion")
        var results: [Bool] = []
        M9TalkNativeHost.guarded("test", timeout: 0.1, attempt: { finish in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { finish(true) }
        }, completion: { ok in results.append(ok); done.fulfill() })
        wait(for: [done], timeout: 3)
        let later = expectation(description: "later")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { later.fulfill() }
        wait(for: [later], timeout: 3)
        XCTAssertEqual(results, [false])
    }

    func testAnAnswerBeforeTheTimeoutWins() {
        let done = expectation(description: "completion")
        var results: [Bool] = []
        M9TalkNativeHost.guarded("test", timeout: 2, attempt: { finish in finish(true) }, completion: { ok in results.append(ok); done.fulfill() })
        wait(for: [done], timeout: 3)
        XCTAssertEqual(results, [true])
    }

    @MainActor
    func testClosingTheHostResetsTheOpenedForCallFlag() {
        M9TalkNativeHost.openedOnlyForCall = true
        M9TalkNativeHost.close(animated: false)
        XCTAssertFalse(M9TalkNativeHost.openedOnlyForCall)
    }

    @MainActor
    func testEnsurePresentedForAnUnknownAccountFailsAndLeavesNoFlag() {
        let done = expectation(description: "completion")
        var results: [Bool] = []
        M9TalkNativeHost.ensurePresented(talkAccountId: "nobody@nowhere", timeout: 1) { ok in results.append(ok); done.fulfill() }
        wait(for: [done], timeout: 4)
        XCTAssertEqual(results, [false])
        XCTAssertFalse(M9TalkNativeHost.openedOnlyForCall)
    }
}

/// Minimized call tile: corner snap (pure geometry).
final class M9TileMathTests: XCTestCase {
    private let container = CGSize(width: 390, height: 844)
    private let safe = UIEdgeInsets(top: 47, left: 0, bottom: 34, right: 0)

    func testSizeFollowsOrientation() {
        XCTAssertEqual(M9TileMath.size(in: container), CGSize(width: 120, height: 160))
        XCTAssertEqual(M9TileMath.size(in: CGSize(width: 844, height: 390)), CGSize(width: 160, height: 120))
    }

    func testCornersStayInsideTheSafeArea() {
        let size = M9TileMath.size(in: container)
        for corner in M9TileCorner.allCases {
            let o = M9TileMath.origin(for: corner, size: size, container: container, safe: safe)
            XCTAssertGreaterThanOrEqual(o.x, safe.left + M9TileMath.margin)
            XCTAssertLessThanOrEqual(o.x + size.width, container.width - safe.right - M9TileMath.margin)
            XCTAssertGreaterThanOrEqual(o.y, safe.top + M9TileMath.margin)
            XCTAssertLessThanOrEqual(o.y + size.height, container.height - safe.bottom - M9TileMath.margin)
        }
    }

    func testReleaseSnapsToNearestCornerAndFollowsTheThrow() {
        let size = M9TileMath.size(in: container)
        // dropped near the bottom left, no speed
        XCTAssertEqual(M9TileMath.nearestCorner(center: CGPoint(x: 90, y: 700), velocity: .zero, size: size, container: container, safe: safe), .bottomLeading)
        // dropped in the middle of the left edge but thrown hard to the top right
        XCTAssertEqual(M9TileMath.nearestCorner(center: CGPoint(x: 100, y: 430), velocity: CGPoint(x: 900, y: -2500), size: size, container: container, safe: safe), .topTrailing)
    }
}

/// A minimized call dies with its removed account even when Conversas is already closed (no host to guard on).
final class M9MinimizedCallAccountRemovalTests: XCTestCase {
    @MainActor
    func testRemovedAccountHangsUpMinimizedCallWithoutHost() async {
        let account = TalkAccount()
        account.accountId = "m9-test-removed"
        let room = NCRoom()
        room.token = "m9tok"
        room.accountId = account.accountId
        let call = CallViewController(for: room, withAccount: account, audioOnly: true)
        call.delegate = NCRoomsManager.shared
        call.loadViewIfNeeded()
        NCRoomsManager.shared.callViewController = call
        call.didMinimize()
        XCTAssertTrue(call.isMinimized)
        XCTAssertNil(M9TalkNativeHost.presented, "Conversas is closed")

        await M9TalkAccountBridge.closeHost(ofRemovedAccount: "m9-test-other")
        XCTAssertTrue(call.isMinimized, "another account's removal leaves the call alone")

        await M9TalkAccountBridge.closeHost(ofRemovedAccount: account.accountId)
        XCTAssertFalse(call.isMinimized, "the minimized call was hung up")
        XCTAssertNil(NCRoomsManager.shared.callViewController)
    }
}

// MARK: - Add person (peer receives switchto) and the meeting e-mail error

final class M9SwitchToSpy: NSObject, NCExternalSignalingControllerDelegate {
    var switched: [String] = []
    func externalSignalingController(_ c: NCExternalSignalingController, didReceivedSignalingMessage signalingMessageDict: [AnyHashable: Any]) {}
    func externalSignalingController(_ c: NCExternalSignalingController, didReceivedParticipantListMessage participantListMessageDict: [AnyHashable: Any]) {}
    func externalSignalingControllerShouldRejoinCall(_ c: NCExternalSignalingController) {}
    func externalSignalingControllerWillRejoinCall(_ c: NCExternalSignalingController) {}
    func externalSignalingController(_ c: NCExternalSignalingController, shouldSwitchToCall roomToken: String) { switched.append(roomToken) }
}

final class M9AddPersonTests: XCTestCase {

    /// The HPB sends target=room, type=switchto to every session of the 1:1 when any peer (Android or iPhone) extends it.
    func testSwitchToEventReachesTheCallScreen() {
        let controller = NCExternalSignalingController(account: TalkAccount(), serverUrl: "https://box.example.test", ticket: "t")
        let spy = M9SwitchToSpy()
        controller.delegate = spy

        controller.processRoomEvent(eventDict: ["type": "switchto", "switchto": ["roomid": "p9p6yt4t"]])
        controller.processRoomEvent(eventDict: ["type": "switchto", "switchto": ["roomid": ""]])
        controller.processRoomEvent(eventDict: ["type": "switchto", "switchto": [:]])

        XCTAssertEqual(spy.switched, ["p9p6yt4t"])
    }

    func testMeetingOrganizerEmailErrorIsNotTheAttendeeMessage() throws {
        XCTAssertEqual(NCAPIController.CreateMeetingResponse(errorKey: "email"), .emailError)
        let key = "Your email is not registered in the Box. Ask the administrator to register it."
        let expected = ["en": key,
                        "pt-BR": "Seu e-mail não está cadastrado no Box. Peça ao administrador para cadastrá-lo."]
        for (lang, text) in expected {
            let path = try XCTUnwrap(Bundle.main.path(forResource: lang, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            XCTAssertEqual(bundle.localizedString(forKey: key, value: nil, table: "Talk"), text, lang)
        }
    }
}
