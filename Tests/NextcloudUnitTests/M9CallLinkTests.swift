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
        XCTAssertEqual(target(base + "?call=tok4567&host=box.meile.com.br"), .init(host: "box.meile.com.br", token: "tok4567"))
        XCTAssertEqual(target("m9box://L2Rhdi9j?call=tok4567&host=box.meile.com.br"), .init(host: "box.meile.com.br", token: "tok4567"))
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
        XCTAssertEqual(M9CallLink.target(inTexts: ["https://box.meile.com.br/call/aBc12345"]), .init(host: "box.meile.com.br", token: "aBc12345"))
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
        .init(account: "a@box.mav.com.br", host: "box.mav.com.br"),
        .init(account: "b@box.teste16.m9network.cloud", host: "box.teste16.m9network.cloud"),
        .init(account: "c@box.teste16.m9network.cloud", host: "box.teste16.m9network.cloud"),
    ]

    func testExactHost() {
        XCTAssertEqual(M9CallLink.resolve(host: "box.mav.com.br", candidates: accounts), .exact("a@box.mav.com.br"))
        XCTAssertEqual(M9CallLink.resolve(host: "BOX.MAV.COM.BR", candidates: accounts), .exact("a@box.mav.com.br"))
        XCTAssertEqual(M9CallLink.resolve(host: "box.teste16.m9network.cloud", candidates: accounts), .exact("b@box.teste16.m9network.cloud"))
        XCTAssertEqual(M9CallLink.resolve(host: "box.teste16.m9network.cloud", candidates: accounts, active: "c@box.teste16.m9network.cloud"), .exact("c@box.teste16.m9network.cloud"))
    }

    func testAliasProbesEveryAccountAndUnknownWithoutAccounts() {
        XCTAssertEqual(M9CallLink.resolve(host: "box.meile.com.br", candidates: accounts), .probe(accounts.map(\.account)))
        XCTAssertEqual(M9CallLink.resolve(host: "box.meile.com.br", candidates: []), .none)
    }

    func testFirstAccountSeeingTheRoomWinsInListOrder() async {
        let list = ["a", "b", "c"]
        let slowFirst = await M9CallLink.firstAccountSeeingRoom(list) { account in
            if account == "b" { try? await Task.sleep(for: .milliseconds(150)) }
            return account != "a"
        }
        XCTAssertEqual(slowFirst, "b")                                            // list order, not who answered first
        let none = await M9CallLink.firstAccountSeeingRoom(list) { _ in false }
        XCTAssertNil(none)
        let empty = await M9CallLink.firstAccountSeeingRoom([]) { _ in true }
        XCTAssertNil(empty)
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
