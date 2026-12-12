// M9 Box: tests of the meeting link (m9box://call), the calendar marker and the account decision.
import XCTest
@testable import Nextcloud

final class M9CallLinkTests: XCTestCase {

    private func target(_ string: String) -> M9CallLink.Target? { URL(string: string).flatMap { M9CallLink.target(from: $0) } }

    // MARK: parser

    func testCanonicalLink() {
        XCTAssertEqual(target("m9box://call?host=box.teste16.m9network.cloud&token=abc123XY"), .init(host: "box.teste16.m9network.cloud", token: "abc123XY"))
        XCTAssertEqual(target("M9BOX://CALL?host=Box.Example.COM&token=abcd"), .init(host: "box.example.com", token: "abcd"))
    }

    func testCalendarMarkerWithTarget() {
        // a real marker is base64 of "href#start": it may hold "/" and "+" and "=" (host, path, query of the URL)
        let base = "m9box://" + Data("/remote.php/dav/calendars/u/a/e??>.ics#1700000000.0".utf8).base64EncodedString()
        XCTAssertTrue(base.dropFirst(8).contains("/") || base.dropFirst(8).contains("+") || base.hasSuffix("="))
        XCTAssertEqual(target(base + "?call=tok4567&host=box.alias.example"), .init(host: "box.alias.example", token: "tok4567"))
        XCTAssertEqual(target("m9box://L2Rhdi9j?call=tok4567&host=box.alias.example"), .init(host: "box.alias.example", token: "tok4567"))
        XCTAssertTrue(M9CallLink.isCallURL(URL(string: "m9box://abcDEF==?call=tok4567&host=box.x.com")!))
    }

    func testPlainMarkerIsNotACallLink() {
        let marker = URL(string: "m9box://L2Rhdi9jYWxlbmRhci9hLmljcyMxMjM0")!
        XCTAssertFalse(M9CallLink.isCallURL(marker))
        XCTAssertNil(M9CallLink.target(from: marker))
    }

    func testInvalidLinks() {
        XCTAssertNil(target("https://box.x.com/call/abcd1234"))
        XCTAssertNil(target("m9box://call"))
        XCTAssertNil(target("m9box://call?host=box.x.com"))
        XCTAssertNil(target("m9box://call?token=abcd"))
        XCTAssertNil(target("m9box://call?host=box.x.com&token=abc"))                     // too short
        XCTAssertNil(target("m9box://call?host=box.x.com&token=abcd/../x"))               // not alphanumeric
        XCTAssertNil(target("m9box://call?host=box.x.com&token=" + String(repeating: "a", count: 33)))
        XCTAssertNil(target("m9box://call?host=box.x.com/path&token=abcd"))               // a path is not a host
        XCTAssertNil(target("m9box://call?host=user@box.x.com&token=abcd"))
        XCTAssertNil(target("m9box://call?host=box.x.com:8443&token=abcd"))               // no port
        XCTAssertNil(target("m9box://call?host=localhost&token=abcd"))
        XCTAssertNil(target("m9box://call?host=-box.x.com&token=abcd"))
        XCTAssertNil(target("m9box://call?host=box..x.com&token=abcd"))
    }

    func testWebLinkInTexts() {
        XCTAssertEqual(M9CallLink.target(inTexts: ["https://box.alias.example/call/aBc12345"]), .init(host: "box.alias.example", token: "aBc12345"))
        XCTAssertEqual(M9CallLink.target(inTexts: ["Reunião: https://box.x.com/index.php/call/aBc12345 \n"]), .init(host: "box.x.com", token: "aBc12345"))
        XCTAssertEqual(M9CallLink.target(inTexts: [nil, "sem link", "ver https://box.y.org/call/zzzz9999."]), .init(host: "box.y.org", token: "zzzz9999"))
        XCTAssertNil(M9CallLink.target(inTexts: ["https://box.x.com/apps/files", "https://box.x.com/call/ab"]))
        XCTAssertNil(M9CallLink.target(inTexts: [nil]))
        // the first link wins, location before description
        XCTAssertEqual(M9CallLink.target(inTexts: ["https://box.a.com/call/aaaa1111", "https://box.b.com/call/bbbb2222"])?.host, "box.a.com")
    }

    // MARK: calendar marker

    func testMarkerBuildAndNormalise() {
        let base = "m9box://" + Data("/dav/calendars/u/a/e.ics#1700000000.0".utf8).base64EncodedString()
        let t = M9CallLink.Target(host: "box.x.com", token: "abcd1234")
        let withTarget = M9CallLink.marker(base: base, target: t)
        XCTAssertEqual(withTarget, base + "?call=abcd1234&host=box.x.com")
        XCTAssertEqual(M9CallLink.marker(base: base, target: nil), base)
        XCTAssertEqual(M9CallLink.normalise(marker: withTarget), base)
        XCTAssertEqual(M9CallLink.normalise(marker: base), base)                 // old marker, no query: still matches
        // the marker with a target still parses back
        XCTAssertEqual(URL(string: withTarget).flatMap { M9CallLink.target(from: $0) }, t)
    }

    /// The pull keys the existing events by the normalised marker: an event written by the previous version (no query)
    /// is found by the key of the new one, so the first sync after the update updates it and never duplicates it.
    func testExistingIndexFindsOldAndNewMarkers() {
        let base = "m9box://" + Data("/dav/x.ics#1".utf8).base64EncodedString()
        let old = base, new = base + "?call=abcd1234&host=box.x.com"
        var index = [String: String]()
        index[M9CallLink.normalise(marker: old)] = "old-event"
        XCTAssertEqual(index[base], "old-event")
        index[M9CallLink.normalise(marker: new)] = "new-event"
        XCTAssertEqual(index.count, 1)
        XCTAssertTrue(new.hasPrefix("m9box://"))                                  // the push filter keeps skipping it
    }

    // MARK: account decision

    private let accounts: [M9CallLink.Candidate] = [
        .init(account: "a@box.cliente.example", host: "box.cliente.example"),
        .init(account: "b@box.teste16.m9network.cloud", host: "box.teste16.m9network.cloud"),
        .init(account: "c@box.teste16.m9network.cloud", host: "box.teste16.m9network.cloud"),
    ]

    func testExactHost() {
        XCTAssertEqual(M9CallLink.resolve(host: "box.cliente.example", candidates: accounts), .exact("a@box.cliente.example"))
        XCTAssertEqual(M9CallLink.resolve(host: "BOX.CLIENTE.EXAMPLE", candidates: accounts), .exact("a@box.cliente.example"))
        XCTAssertEqual(M9CallLink.resolve(host: "box.teste16.m9network.cloud", candidates: accounts), .exact("b@box.teste16.m9network.cloud"))
        XCTAssertEqual(M9CallLink.resolve(host: "box.teste16.m9network.cloud", candidates: accounts, active: "c@box.teste16.m9network.cloud"), .exact("c@box.teste16.m9network.cloud"))
    }

    func testAliasProbesEveryAccountAndUnknownWithoutAccounts() {
        XCTAssertEqual(M9CallLink.resolve(host: "box.alias.example", candidates: accounts), .probe(accounts.map(\.account)))
        XCTAssertEqual(M9CallLink.resolve(host: "box.alias.example", candidates: []), .none)
    }

    // MARK: decision (mocked servers)

    private func decide(_ host: String, _ list: [M9CallLink.Candidate], active: String? = nil, budget: Duration = .seconds(5),
                        _ room: @escaping @Sendable (String) async -> M9CallLink.Room) async -> M9CallLink.Outcome {
        await M9CallLink.decide(host: host, candidates: list, active: active, budget: budget, room: room)
    }

    func testNoAccountIsNotInApp() async {
        let outcome = await decide("box.x.com", []) { _ in XCTFail("no server to ask"); return .unreachable }
        XCTAssertEqual(outcome, .notInApp)
    }

    func testExactHostNotFoundDoesNotOpenNorSwitch() async {
        let notFound = await decide("box.cliente.example", accounts) { _ in .notFound }
        XCTAssertEqual(notFound, .notFoundInAccount)
    }

    // D3: the exact host's server failing (timeout, offline, 5xx) says "check your connection"; the chat is not opened.
    func testExactHostUnreachableAsksToCheckTheConnection() async {
        let outcome = await decide("box.cliente.example", accounts) { _ in .unreachable }
        XCTAssertEqual(outcome, .unreachable)
        let found = await decide("box.cliente.example", accounts) { _ in seen }
        XCTAssertEqual(found, .open(account: "a@box.cliente.example", room: seen))
    }

    func testAliasStopsAtTheFirstAccountThatSeesTheRoom() async {
        let outcome = await decide("box.alias.example", accounts, budget: .seconds(5)) { account in
            if account == "b@box.teste16.m9network.cloud" { return seen }
            try? await Task.sleep(for: .seconds(30))          // the others never answer: the decision must not wait for them
            return .notFound
        }
        XCTAssertEqual(outcome, .open(account: "b@box.teste16.m9network.cloud", room: seen))
    }

    func testAliasNotFoundVersusUnreachableVersusMixed() async {
        let notFound = await decide("box.alias.example", accounts) { _ in .notFound }
        XCTAssertEqual(notFound, .notInApp)                                       // the servers answered, none sees the room
        let down = await decide("box.alias.example", accounts) { _ in .unreachable }
        XCTAssertEqual(down, .unreachable)                                        // every probe failed: says nothing about the accounts
        let mixed = await decide("box.alias.example", accounts) { $0.hasPrefix("a") ? .unreachable : .notFound }
        XCTAssertEqual(mixed, .unreachable)                                       // one account may hold the room: not "sign in elsewhere"
    }

    func testAliasBudgetExpiringWithOne404IsUnreachable() async {
        let outcome = await decide("box.alias.example", accounts, budget: .milliseconds(300)) { account in
            if account == "a@box.cliente.example" { return .notFound }
            try? await Task.sleep(for: .seconds(30))
            return .notFound
        }
        XCTAssertEqual(outcome, .unreachable)
    }

    func testAliasWholeResolutionIsBounded() async {
        let started = ContinuousClock.now
        let outcome = await decide("box.alias.example", accounts, budget: .milliseconds(300)) { _ in
            try? await Task.sleep(for: .seconds(30))
            return .notFound
        }
        XCTAssertEqual(outcome, .unreachable)                                     // nobody answered inside the budget
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(5))
    }

    func testAliasAsksAtMostEightAccountsActiveFirst() async {
        let many = (1...12).map { M9CallLink.Candidate(account: "u\($0)@box.\($0).com", host: "box.\($0).com") }
        let asked = AskedAccounts()
        _ = await decide("box.alias.example", many, active: "u11@box.11.com") { account in
            await asked.add(account)
            return .notFound
        }
        let list = await asked.list
        XCTAssertEqual(list.count, 8)
        XCTAssertTrue(list.contains("u11@box.11.com"))
        XCTAssertFalse(list.contains("u12@box.12.com"))
    }

    // MARK: room answer

    func testRoomAnswer() {
        let call = Data(#"{"ocs":{"data":{"token":"abcd","hasCall":true,"recordingConsent":0}}}"#.utf8)
        let consent = Data(#"{"ocs":{"data":{"token":"abcd","hasCall":true,"recordingConsent":1}}}"#.utf8)
        let idle = Data(#"{"ocs":{"data":{"token":"abcd","hasCall":false}}}"#.utf8)
        XCTAssertEqual(M9CallLinkRouter.parse(status: 200, body: call), .found(hasCall: true, recordingConsent: false))
        XCTAssertEqual(M9CallLinkRouter.parse(status: 200, body: consent), .found(hasCall: true, recordingConsent: true))
        XCTAssertEqual(M9CallLinkRouter.parse(status: 200, body: idle), .found(hasCall: false, recordingConsent: false))
        XCTAssertEqual(M9CallLinkRouter.parse(status: 404, body: Data()), .notFound)
        XCTAssertEqual(M9CallLinkRouter.parse(status: 403, body: Data()), .notFound)
        XCTAssertEqual(M9CallLinkRouter.parse(status: 500, body: Data()), .unreachable)
        XCTAssertEqual(M9CallLinkRouter.parse(status: 401, body: Data()), .unreachable)
    }
}

private let seen = M9CallLink.Room.found(hasCall: true, recordingConsent: false)

private actor AskedAccounts {
    private(set) var list = [String]()
    func add(_ account: String) { list.append(account) }
}

// M9 Box: the router of the meeting link: D5 (no account), the latest link replaces the pending one, one alert at a time.
@MainActor
final class M9CallLinkRouterTests: XCTestCase {

    private func withSeams(_ body: () async -> Void) async {
        let (accounts, ask, show, handler) = (M9CallLinkRouter.hasAccounts, M9CallLinkRouter.askRoom, M9CallLinkRouter.showAlert, M9CallLinkRouter.handler)
        await body()
        (M9CallLinkRouter.hasAccounts, M9CallLinkRouter.askRoom, M9CallLinkRouter.showAlert, M9CallLinkRouter.handler) = (accounts, ask, show, handler)
    }

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ item: String) { lock.lock(); items.append(item); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
    }

    // D5: no account at all answers at once, without waiting for the main screen (waitUntilReady would block 25 s).
    func testNoAccountAnswersAtOnceWithoutTheMainScreen() async {
        await withSeams {
            let shown = Log()
            M9CallLinkRouter.hasAccounts = { false }
            M9CallLinkRouter.askRoom = { _, _ in XCTFail("no server to ask"); return .unreachable }
            M9CallLinkRouter.showAlert = { shown.add($0) }
            let started = Date()
            await M9CallLinkRouter.handle(M9CallLink.Target(host: "box.x.com", token: "abcd1234"))
            XCTAssertLessThan(Date().timeIntervalSince(started), 1)
            XCTAssertEqual(shown.all.count, 1)
            XCTAssertTrue(shown.all[0].hasPrefix("This meeting is from an account that is not in the app"))
        }
    }

    // Acceptance 4: the latest link replaces the pending one; the first one is cancelled and never gets to open.
    func testLatestLinkReplacesThePendingOne() async {
        await withSeams {
            let log = Log()
            M9CallLinkRouter.handler = { target in
                log.add("start \(target.token)")
                do { try await Task.sleep(for: .seconds(30)) } catch { log.add("cancelled \(target.token)"); return }
                log.add("opened \(target.token)")
            }
            M9CallLinkRouter.open(URL(string: "m9box://call?host=box.x.com&token=first1111")!)
            try? await Task.sleep(for: .milliseconds(200))
            let firstTask = M9CallLinkRouter.current
            M9CallLinkRouter.open(URL(string: "m9box://call?host=box.x.com&token=second222")!)
            try? await Task.sleep(for: .milliseconds(300))
            XCTAssertTrue(firstTask?.isCancelled == true)
            XCTAssertEqual(Set(log.all), ["start first1111", "cancelled first1111", "start second222"])  // never "opened first1111"
            XCTAssertEqual(log.all.count, 3)
            M9CallLinkRouter.current?.cancel()
        }
    }

    // Acceptance 4: a second message does not stack a second alert, it replaces the text of the one on screen.
    func testSecondAlertReusesTheOneOnScreen() async {
        guard let window = UIApplication.shared.mainAppWindow, window.rootViewController != nil else { return XCTFail("no window") }
        await M9CallLinkRouter.alert("This link is not valid.")
        try? await Task.sleep(for: .milliseconds(800))
        let first = M9CallLinkRouter.shownAlert
        XCTAssertNotNil(first)
        await M9CallLinkRouter.alert("The meeting was not found in this account.")
        try? await Task.sleep(for: .milliseconds(800))
        XCTAssertTrue(M9CallLinkRouter.shownAlert === first)
        XCTAssertEqual(first?.message, TalkLocalizedString("The meeting was not found in this account.", comment: ""))
        var top = window.rootViewController, alerts = 0
        while let controller = top { if controller is UIAlertController { alerts += 1 }; top = controller.presentedViewController }
        XCTAssertEqual(alerts, 1)
        first?.dismiss(animated: false)
    }
}
