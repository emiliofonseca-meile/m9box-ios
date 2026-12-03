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
        app.launchArguments += ["-AppleLanguages", "(pt-BR)", "-AppleLocale", "pt_BR"]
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

    var inputBar: XCUIElement { app.otherElements["SLKTextInputbar"] }
    var textInput: XCUIElement { inputBar.textViews.firstMatch }
    let roomName = "Teste Conversas nativo"

    func createDisposableRoom() {
        XCTAssertTrue(openConversas(), "Conversas row")
        sleep(8)
        app.buttons["Criar ou entrar em uma conversa"].tap()
        app.staticTexts["Criar uma nova conversa"].tap()
        let nav = app.navigationBars["Nova conversa"].firstMatch
        XCTAssertTrue(nav.waitForExistence(timeout: 10))
        sleep(1)
        app.typeText(roomName)
        shot("ios-chat-w01-create-form")
        let create = app.navigationBars["Nova conversa"].buttons["Criar"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        create.tap()
        XCTAssertTrue(textInput.waitForExistence(timeout: 40), "chat input after creating the room")
        sleep(3)
        shot("ios-chat-w02-room-created")
    }

    func send(_ text: String) {
        textInput.tap()
        app.typeText(text)
        let b = inputBar.buttons.matching(NSPredicate(format: "label IN %@", ["Enviar mensagem", "Send message"])).firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 5), "send button")
        b.tap()
        sleep(3)
    }

    func btn(_ labels: [String], in root: XCUIElement? = nil) -> XCUIElement {
        (root ?? app).buttons.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
    }

    func menu(of cell: XCUIElement, tap labels: [String]) {
        cell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).press(forDuration: 2.0)
        let b = btn(labels)
        XCTAssertTrue(b.waitForExistence(timeout: 10), "context menu item \(labels)")
        b.tap()
        sleep(2)
    }

    func sentCell(containing text: String) -> XCUIElement {
        app.cells.matching(identifier: "CellMessageSent").containing(NSPredicate(format: "label CONTAINS %@ OR identifier == 'x'", text)).firstMatch
    }

    // Deletes the open disposable room from its info screen (only after proving it holds our marker message)
    func deleteOpenRoom() {
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "label CONTAINS 'M9-IOS-CHAT'")).firstMatch.exists, "open room is ours (marker message present)")
        app.navigationBars.firstMatch.staticTexts[roomName].firstMatch.tap()
        sleep(2)
        shot("ios-chat-w90-room-info")
        let del = app.buttons["Excluir conversa"]
        for _ in 0..<10 where !del.isHittable { app.swipeUp() }
        app.swipeUp()
        del.tap()
        sleep(1)
        shot("ios-chat-w91-delete-confirm")
        app.alerts.buttons["Excluir"].firstMatch.tap()
        sleep(5)
    }

    func testChatWrites() throws {
        login()
        for _ in 0..<4 { dismissAlerts(); sleep(1) }
        createDisposableRoom()
        send("M9-IOS-CHAT texto de teste")
        shot("ios-chat-w03-text-sent")
        let first = app.cells["CellMessageSent"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 20), "sent message cell")

        // reaction
        first.press(forDuration: 2.0)
        let thumb = app.buttons["👍"].firstMatch
        XCTAssertTrue(thumb.waitForExistence(timeout: 10)); thumb.tap(); sleep(3)
        shot("ios-chat-w05-reaction")
        XCTAssertTrue(app.staticTexts["👍 1"].waitForExistence(timeout: 15), "reaction visible")

        // reply
        menu(of: first, tap: ["Responder", "Reply"])
        shot("ios-chat-w06-reply-composing")
        send("M9-IOS-CHAT resposta")
        shot("ios-chat-w07-reply-sent")

        // mention
        textInput.tap()
        app.typeText("@Te")
        let ac = app.tables.cells["AutoCompletionCellIdentifier"].firstMatch
        XCTAssertTrue(ac.waitForExistence(timeout: 15), "mention suggestions")
        shot("ios-chat-w08-mention-suggestions")
        ac.tap(); sleep(1)
        shot("ios-chat-w09-mention-inserted")
        let sendB = btn(["Enviar mensagem", "Send message"], in: inputBar)
        sendB.tap(); sleep(4)
        shot("ios-chat-w10-mention-sent")

        // edit own message (the last one)
        let cells = app.cells.matching(identifier: "CellMessageSent")
        let last = cells.element(boundBy: cells.count - 1)
        menu(of: last, tap: ["Editar", "Edit"])
        shot("ios-chat-w11-edit-composing")
        app.typeText(" editado")
        let save = btn(["Salvar alterações", "Save changes"], in: inputBar)
        XCTAssertTrue(save.waitForExistence(timeout: 5), "save edit button")
        save.tap(); sleep(4)
        shot("ios-chat-w12-edited")

        // delete own message (the reply)
        let c2 = app.cells.matching(identifier: "CellMessageSent")
        let target = c2.element(boundBy: c2.count - 1)
        menu(of: target, tap: ["Excluir", "Delete"])
        shot("ios-chat-w13-delete-prompt")
    }

    // Removes the disposable rooms this suite created (identified by the marker in their last message, never by name alone)
    func testCleanupDisposableRooms() throws {
        login()
        for _ in 0..<4 { dismissAlerts(); sleep(1) }
        XCTAssertTrue(openConversas(), "Conversas row")
        sleep(8)
        var n = 0
        while n < 6 {
            let c = app.cells.containing(NSPredicate(format: "label CONTAINS 'M9-IOS-CHAT'")).firstMatch
            if !c.waitForExistence(timeout: 5) { break }
            c.tap()
            XCTAssertTrue(textInput.waitForExistence(timeout: 30))
            sleep(3)
            deleteOpenRoom()
            shot("ios-chat-cleanup-\(n)")
            n += 1
            if !app.buttons["Criar ou entrar em uma conversa"].waitForExistence(timeout: 8) { _ = openConversas() }
            sleep(4)
        }
        shot("ios-chat-cleanup-final")
    }
}
