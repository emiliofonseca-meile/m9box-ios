// M9 Box: UI proof of the native Conversas (talk-ios inside the app) against the review server.
// Credentials come from the environment (TEST_RUNNER_M9_DEMO_USER / TEST_RUNNER_M9_DEMO_PASSWORD), never from
// launch arguments, and are never printed. Screenshots go to M9_DEBUG_DIR.
import XCTest

@MainActor
final class M9BoxTalkUITests: XCTestCase {
    var app: XCUIApplication!
    let env = ProcessInfo.processInfo.environment
    var dbg: String { env["M9_DEBUG_DIR"] ?? NSTemporaryDirectory() }

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        for (desc, labels) in [("notif", ["Allow", "Permitir", "Allow While Using App", "OK"]),
                               ("generic", ["Continue", "Continuar", "Not Now", "Agora não"])] {
            addUIInterruptionMonitor(withDescription: desc) { alert in
                for l in labels where alert.buttons[l].exists { alert.buttons[l].tap(); return true }
                return false
            }
        }
        app.launch()
    }

    func shot(_ name: String) {
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dbg)/\(name).png"))
        try? app.debugDescription.write(toFile: "\(dbg)/\(name).txt", atomically: true, encoding: .utf8)
    }

    func dismissAlerts() {
        let labels = ["Not Now", "Agora não", "Agora Não", "Continue", "Continuar", "Allow", "Permitir", "Allow While Using App"]
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for a in app.alerts.allElementsBoundByIndex + sb.alerts.allElementsBoundByIndex where a.exists {
            for l in labels where a.buttons[l].exists { a.buttons[l].tap(); break }
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)).tap() // lets the interruption monitor fire
    }

    func login() {
        let email = env["M9_DEMO_USER"] ?? "", pass = env["M9_DEMO_PASSWORD"] ?? ""
        if app.tabBars.firstMatch.waitForExistence(timeout: 8) { return } // already signed in
        if app.buttons["login"].waitForExistence(timeout: 15) { app.buttons["login"].tap() }
        let e = app.textFields["m9boxLoginEmail"]
        XCTAssertTrue(e.waitForExistence(timeout: 30), "email field")
        e.tap(); e.typeText(email)
        let p = app.secureTextFields["m9boxLoginPassword"]
        p.tap(); p.typeText(pass)
        app.buttons["m9boxLoginSubmit"].tap()
        var t = 0
        while !app.tabBars.firstMatch.exists && t < 90 { dismissAlerts(); sleep(1); t += 1 }
        XCTAssertTrue(app.tabBars.firstMatch.exists, "tab bar after login")
    }

    func openConversas() -> Bool {
        let more = app.tabBars.buttons.matching(NSPredicate(format: "label IN %@", ["Mais", "More"])).firstMatch
        let files = app.tabBars.buttons.matching(NSPredicate(format: "label IN %@", ["Arquivos", "Files"])).firstMatch
        let labels = ["Conversas", "Conversations"]
        for _ in 0..<6 {
            more.tap()
            let end = Date().addingTimeInterval(6)
            while Date() < end {
                for l in labels {
                    let q = app.staticTexts[l]
                    if q.exists && q.isHittable { q.tap(); return true }
                }
                usleep(500_000)
            }
            files.tap(); sleep(3)
        }
        return false
    }

    func testNativeConversations() throws {
        login()
        for _ in 0..<8 { dismissAlerts(); sleep(1) }
        shot("ios-00-after-login")
        XCTAssertTrue(openConversas(), "Conversas row in More")
        sleep(12) // account bridge, capabilities, rooms
        shot("ios-01-list")
        // the real list of the review account
        let demo = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Equipe")).firstMatch
        XCTAssertTrue(demo.waitForExistence(timeout: 40), "conversation list shows the review conversations")
        shot("ios-02-list-loaded")
        demo.tap()
        sleep(10)
        shot("ios-03-chat-open")
    }

    // Update proof: runs on top of an install of the base build (already signed in). No login here: the app database
    // (explicit Realm classes) must open with the old data, and the Conversas row must appear after the plan probe.
    func testUpgradeKeepsData() throws {
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40), "tab bar without signing in again")
        for _ in 0..<6 { dismissAlerts(); sleep(1) }
        let files = app.tabBars.buttons.matching(NSPredicate(format: "label IN %@", ["Arquivos", "Files"])).firstMatch
        files.tap(); sleep(15)
        shot("ios-upg-2-new-files")
        XCTAssertTrue(app.staticTexts["Fotos"].exists, "files of the old database are listed")
        XCTAssertTrue(openConversas(), "Conversas row appears after the plan probe")
        sleep(8)
        shot("ios-upg-3-new-conversas")
    }
}
