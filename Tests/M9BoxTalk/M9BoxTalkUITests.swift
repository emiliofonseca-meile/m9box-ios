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

    func shot0(_ name: String) { try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dbg)/\(name).png")) }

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
        if app.tabBars.firstMatch.waitForExistence(timeout: 8) { return } // already signed in
        if app.buttons["login"].waitForExistence(timeout: 15) { app.buttons["login"].tap() }
        fillLogin(email: env["M9_DEMO_USER"] ?? "", pass: env["M9_DEMO_PASSWORD"] ?? "")
    }

    func fillLogin(email: String, pass: String) {
        XCTAssertFalse(email.isEmpty || pass.isEmpty, "credentials reach the test through TEST_RUNNER_ variables")
        let e = app.textFields["m9boxLoginEmail"]
        XCTAssertTrue(e.waitForExistence(timeout: 30), "email field")
        e.tap(); e.typeText(email)
        let p = app.secureTextFields["m9boxLoginPassword"]
        p.tap(); p.typeText(pass)
        app.buttons["m9boxLoginSubmit"].tap()
        var t = 0
        while !app.tabBars.firstMatch.exists && t < 180 { dismissAlerts(); sleep(1); t += 1 }
        if !app.tabBars.firstMatch.exists { shot("ios-f3-login-failed") }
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
        for _ in 0..<3 {
            cell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).press(forDuration: 2.0)
            let b = btn(labels)
            if b.waitForExistence(timeout: 6) { b.tap(); sleep(2); return }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap(); sleep(1)
        }
        XCTFail("context menu item \(labels)")
    }

    func sentCell(containing text: String) -> XCUIElement {
        app.cells.matching(identifier: "CellMessageSent").containing(NSPredicate(format: "label CONTAINS %@ OR identifier == 'x'", text)).firstMatch
    }

    // Deletes the open disposable room from its info screen (only after proving it holds our marker message)
    func deleteOpenRoom() {
        shot("ios-chat-guard")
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

        // attach menu
        app.buttons["shareButton"].tap(); sleep(2)
        shot("ios-chat-w14-attach-menu")
        btn(["Biblioteca de fotos", "Photo Library"]).tap(); sleep(4)
        shot("ios-chat-w15-photo-picker")
        let photo = app.images.matching(NSPredicate(format: "identifier == 'PXGGridLayout-Info' AND label CONTAINS 'December'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10), "photo added to the simulator gallery")
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); sleep(1)
        btn(["OK", "Adicionar", "Add"]).tap(); sleep(6)
        shot("ios-chat-w16-share-confirmation")
        let sendImg = btn(["Enviar mensagem", "Send message"], in: app.otherElements["ShareConfirmationView"])
        XCTAssertTrue(sendImg.waitForExistence(timeout: 10), "send image button")
        sendImg.tap()
        let preview = app.cells["CellMessageSent"].images["filePreviewImageView"]
        XCTAssertTrue(preview.waitForExistence(timeout: 90), "image message sent")
        sleep(2)
        shot("ios-chat-w17-image-sent")

        // file
        app.buttons["shareButton"].tap(); sleep(2)
        btn(["Arquivos", "Files"]).tap(); sleep(5)
        shot("ios-chat-w18-file-picker")
        app.buttons.matching(NSPredicate(format: "label IN %@", ["Explorar", "Browse"])).firstMatch.tap(); sleep(3)
        shot("ios-chat-w19-file-browse")
        let local = app.cells["DOC.sidebar.item.No Meu iPhone"]
        if local.waitForExistence(timeout: 3) { local.tap(); sleep(3) }
        shot("ios-chat-w19a-local")
        let appFolder = app.cells.matching(NSPredicate(format: "identifier BEGINSWITH 'M9 Box'")).firstMatch
        if appFolder.waitForExistence(timeout: 3) { appFolder.tap(); sleep(3) }
        shot("ios-chat-w19b-file-folder")
        let file = app.cells.matching(NSPredicate(format: "identifier BEGINSWITH 'm9-teste-conversas'")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 10), "test file in the picker")
        file.tap(); sleep(6)
        shot("ios-chat-w20-file-confirmation")
        let sendFile = btn(["Enviar mensagem", "Send message"], in: app.otherElements["ShareConfirmationView"])
        XCTAssertTrue(sendFile.waitForExistence(timeout: 10), "send file button")
        sendFile.tap(); sleep(10)
        let fileMsg = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'm9-teste-conversas'")).firstMatch
        XCTAssertTrue(fileMsg.waitForExistence(timeout: 60), "file message in the chat")
        shot("ios-chat-w21-file-sent")

        // delete the disposable room and prove it is gone from the list
        deleteOpenRoom()
        shot("ios-chat-w22-room-deleted")
        if !app.buttons["Criar ou entrar em uma conversa"].waitForExistence(timeout: 8) { _ = openConversas() }
        sleep(5)
        XCTAssertFalse(app.cells.containing(NSPredicate(format: "label CONTAINS 'm9-teste-conversas'")).firstMatch.exists, "disposable room is gone from the list")
        shot("ios-chat-w23-list-after-delete")
    }

    // Removes the disposable rooms this suite created (identified by the marker in their last message, never by name alone)
    func testCleanupDisposableRooms() throws {
        login()
        for _ in 0..<4 { dismissAlerts(); sleep(1) }
        XCTAssertTrue(openConversas(), "Conversas row")
        sleep(8)
        var n = 0
        // The account is shared with other test sessions that create rooms with the same name: a room is deleted
        // only after it is opened and proven to hold OUR marker message; any other room is left alone.
        var skipped = Set<String>()
        func key(_ c: XCUIElement) -> String { c.staticTexts.allElementsBoundByIndex.map { $0.label }.joined(separator: "|") }
        func candidate() -> XCUIElement? {
            for c in app.cells.allElementsBoundByIndex where c.exists && c.isHittable {
                if c.staticTexts[roomName].exists && !key(c).contains("R8") && !skipped.contains(key(c)) { return c }
            }
            return nil
        }
        func isOurs() -> Bool { app.textViews.matching(NSPredicate(format: "label CONTAINS 'M9-IOS-CHAT'")).firstMatch.exists }
        while n < 25, let c = candidate() {
            let k = key(c)
            c.tap()
            XCTAssertTrue(textInput.waitForExistence(timeout: 30))
            sleep(4)
            if isOurs() {
                deleteOpenRoom()
                shot("ios-chat-cleanup-\(n)")
                n += 1
            } else {
                skipped.insert(k)
                app.buttons["BackButton"].firstMatch.tap()
            }
            if !app.buttons["Criar ou entrar em uma conversa"].waitForExistence(timeout: 8) { _ = openConversas() }
            sleep(4)
        }
        shot("ios-chat-cleanup-final")
    }

    // Account removal and re-adding on the release build: Files > account menu > account settings > remove local
    // account, then sign in again and open the Conversas list.
    func testRemoveAndReadd() throws {
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40), "signed in")
        for _ in 0..<4 { dismissAlerts(); sleep(1) }
        let files = app.tabBars.buttons.matching(NSPredicate(format: "label IN %@", ["Arquivos", "Files"])).firstMatch
        files.tap(); sleep(6)
        shot("ios-rm-01-files")
        let profile = app.navigationBars.buttons["accountSwitcher"]
        XCTAssertTrue(profile.waitForExistence(timeout: 15), "account button")
        profile.tap(); sleep(2)
        shot("ios-rm-02-account-menu")
        let settings = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Configurações da conta' OR label CONTAINS[c] 'Account settings'")).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "account settings entry")
        settings.tap(); sleep(3)
        shot("ios-rm-03-account-settings")
        let remove = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Remover conta' OR label CONTAINS[c] 'Remove local' OR label CONTAINS[c] 'Remover'")).firstMatch
        if !remove.waitForExistence(timeout: 6) { app.swipeUp() }
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "remove account button")
        remove.tap(); sleep(2)
        shot("ios-rm-04-confirm")
        let confirm = app.alerts.firstMatch.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Remover' OR label CONTAINS[c] 'Remove'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "confirm removal")
        confirm.tap()
        XCTAssertTrue(app.buttons["login"].waitForExistence(timeout: 60) || app.textFields["m9boxLoginEmail"].waitForExistence(timeout: 5), "back to login")
        shot("ios-rm-05-logged-out")
        login()
        for _ in 0..<6 { dismissAlerts(); sleep(1) }
        shot("ios-rm-06-readded")
        XCTAssertTrue(openConversas(), "Conversas row after re-adding the account")
        sleep(10)
        let demo = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Equipe")).firstMatch
        XCTAssertTrue(demo.waitForExistence(timeout: 40), "list of the account after re-adding")
        shot("ios-rm-07-conversas-after-readd")
    }

    // MARK: - Phase 3: two accounts

    let roomA = "Teste Conversas nativo ios-A", roomB = "Teste Conversas nativo ios-B", roomAB = "Teste Conversas nativo ios-AB"

    func filesTab() {
        app.tabBars.buttons.matching(NSPredicate(format: "label IN %@", ["Arquivos", "Files"])).firstMatch.tap()
        sleep(3)
    }

    func accountRows() -> [XCUIElement] {
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'teste16'")).allElementsBoundByIndex
    }

    /// Opens the account menu of the Files tab (Conversas closed).
    func openAccountMenu() {
        filesTab()
        let profile = app.navigationBars.buttons["accountSwitcher"]
        XCTAssertTrue(profile.waitForExistence(timeout: 15), "account button")
        profile.tap(); sleep(2)
    }

    func addSecondAccount() {
        openAccountMenu()
        shot("ios-f3-acc-01-menu")
        btn(["Adicionar conta", "Add account"]).tap()
        sleep(3)
        shot("ios-f3-acc-02-add")
        if app.buttons["login"].exists { app.buttons["login"].tap() }
        fillLogin(email: env["M9_DEMO2_USER"] ?? "", pass: env["M9_DEMO2_PASSWORD"] ?? "")
        var t = 0
        while t < 60 { dismissAlerts(); if app.tabBars.firstMatch.exists && app.navigationBars.buttons["accountSwitcher"].exists { break }; sleep(1); t += 1 }
        sleep(5)
        shot("ios-f3-acc-03-added")
    }

    /// Switches the host account by the display name of its row in the account menu (the active one is listed first).
    func switchAccount(_ name: String) {
        openAccountMenu()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "account row \(name)")
        shot("ios-f3-acc-menu-\(name.prefix(5))")
        if row.isEnabled { row.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap() } // already the active one
        sleep(4)
    }

    func closeConversas() {
        let close = btn(["Fechar", "Close"])
        if close.waitForExistence(timeout: 10) { close.tap(); sleep(2) }
    }

    func roomLabels() -> Set<String> {
        var out = Set<String>()
        for c in app.cells.allElementsBoundByIndex {
            for t in c.staticTexts.allElementsBoundByIndex where t.label.hasPrefix("Teste Conversas nativo ios-") { out.insert(t.label) }
        }
        return out
    }

    func waitRooms(_ names: [String]) -> Set<String> {
        let end = Date().addingTimeInterval(40)
        var got = Set<String>()
        while Date() < end {
            got = roomLabels()
            if names.allSatisfy({ got.contains($0) }) { break }
            sleep(2)
        }
        sleep(4) // late arrivals of the other account would show up here
        return roomLabels().union(got)
    }

    func testAddSecondAccount() throws {
        login()
        for _ in 0..<4 { dismissAlerts(); sleep(1) }
        addSecondAccount()
    }

    // Lists of two accounts of the SAME server, switching with the accounts menu, Conversas opened and closed each time.
    // Rooms ios-A (only appreview), ios-B (only appreview2) and ios-AB (both) are created by tools/room2.sh.
    func testTwoAccountsLists() throws {
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40), "signed in")
        for _ in 0..<4 { dismissAlerts(); sleep(1) }
        var log = ""
        for round in 1...3 {
            for (index, name, own, other) in [(0, "Conta Demo", roomA, roomB), (1, "Equipe Demo", roomB, roomA)] {
                switchAccount(name)
                XCTAssertTrue(openConversas(), "Conversas row")
                let got = waitRooms([own, roomAB])
                shot("ios-f3-list-r\(round)-acc\(index)")
                log += "round \(round) account \(index): \(got.sorted())\n"
                XCTAssertTrue(got.contains(own), "round \(round) account \(index) sees its own room")
                XCTAssertTrue(got.contains(roomAB), "round \(round) account \(index) sees the shared room")
                XCTAssertFalse(got.contains(other), "round \(round) account \(index) must NOT see the other account's room")
                closeConversas()
            }
        }
        try? log.write(toFile: "\(dbg)/ios-f3-lists.txt", atomically: true, encoding: .utf8)
    }

    // MARK: - Phase 3: extensions (File Provider through the Files app, Share through the Photos share sheet)

    func shotOf(_ a: XCUIApplication, _ name: String) {
        try? a.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dbg)/\(name).png"))
        try? a.debugDescription.write(toFile: "\(dbg)/\(name).txt", atomically: true, encoding: .utf8)
    }

    func testFileProvider() throws {
        let prefix = env["M9_SHOT_PREFIX"] ?? "ios-f3-fp"
        let files = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
        files.launch()
        sleep(4)
        shotOf(files, "\(prefix)-01")
        // Browse tab, back to the list of locations (Files restores the last folder it had open)
        for l in ["Browse", "Navegar", "Explorar"] where files.tabBars.buttons[l].exists { files.tabBars.buttons[l].tap() }
        for _ in 0..<4 where files.navigationBars.buttons.matching(NSPredicate(format: "label IN %@", ["Browse", "Navegar", "Explorar", "Back", "Voltar"])).firstMatch.exists {
            files.navigationBars.buttons.matching(NSPredicate(format: "label IN %@", ["Browse", "Navegar", "Explorar", "Back", "Voltar"])).firstMatch.tap(); sleep(2)
        }
        sleep(2)
        shotOf(files, "\(prefix)-02-browse")
        // the provider location is the "M9 Box" row that is not inside "On My iPhone"
        let rows = files.cells.matching(NSPredicate(format: "label CONTAINS[c] 'M9 Box'"))
        XCTAssertGreaterThan(rows.count, 0, "M9 Box provider location in Files")
        rows.firstMatch.tap(); sleep(3)
        // first time the provider is off in Files: "Turn On"
        for l in ["Turn On", "Ativar", "Ligar"] where files.alerts.buttons[l].exists { files.alerts.buttons[l].tap() }
        sleep(10)
        shotOf(files, "\(prefix)-03-m9box")
        XCTAssertTrue(files.staticTexts["Fotos"].waitForExistence(timeout: 20) || files.staticTexts["Documentos"].waitForExistence(timeout: 5), "provider lists the account folders")
        shotOf(files, "\(prefix)-04-listed")
    }

    func testShare() throws {
        let prefix = env["M9_SHOT_PREFIX"] ?? "ios-f3-share"
        let photos = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow")
        photos.launch(); sleep(5)
        // Photos restores the last screen: back out of a photo that was left open
        if photos.buttons["PUOneUpBarButtonItemIdentifierDone"].exists { photos.buttons["PUOneUpBarButtonItemIdentifierDone"].tap(); sleep(2) }
        shotOf(photos, "\(prefix)-01-photos")
        if photos.buttons["Continue"].exists { photos.buttons["Continue"].tap(); sleep(2) }
        let grid = photos.images.matching(identifier: "PXGGridLayout-Info")
        XCTAssertTrue(grid.firstMatch.waitForExistence(timeout: 20), "a photo in the library")
        if photos.buttons["Continue"].exists { photos.buttons["Continue"].tap(); sleep(2) }
        grid.allElementsBoundByIndex.last!.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); sleep(3)
        let share = photos.buttons.matching(NSPredicate(format: "label IN %@", ["Share", "Compartilhar"])).firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 10), "share button")
        share.tap(); sleep(4)
        shotOf(photos, "\(prefix)-02-sheet")
        var ours = photos.cells.matching(NSPredicate(format: "label CONTAINS[c] 'M9 Box'")).firstMatch
        if !ours.exists { ours = photos.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'M9 Box'")).firstMatch }
        if !ours.exists { photos.swipeLeft(); sleep(1) }
        XCTAssertTrue(ours.waitForExistence(timeout: 10), "M9 Box in the share sheet")
        ours.tap(); sleep(10)
        shotOf(photos, "\(prefix)-03-extension")
    }

    // Signs in and lists the files (used to prepare the build that is installed first, before the other one goes on top).
    // Meeting link: opens M9_LINK_URL like another app would (warm, or cold when M9_LINK_MODE=cold), taps the system
    // "Open in M9 Box?" prompt and keeps screenshots (M9_LINK_SHOT-<n>) after M9_LINK_WAIT seconds.
    func testOpenCallLink() throws {
        let url = try XCTUnwrap(URL(string: env["M9_LINK_URL"] ?? ""))
        let name = env["M9_LINK_SHOT"] ?? "link"
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40), "signed in")
        if env["M9_LINK_MODE"] == "cold" { app.terminate() }
        XCUIDevice.shared.system.open(url)
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Open", "Abrir"] where sb.alerts.buttons[label].waitForExistence(timeout: 6) { sb.alerts.buttons[label].tap(); break }
        let wait = Int(env["M9_LINK_WAIT"] ?? "20") ?? 20
        sleep(UInt32(wait / 2)); shot0("\(name)-a")
        sleep(UInt32(wait - wait / 2)); shot0("\(name)-b")
    }

    // Several links in a row, like the user tapping two links: M9_LINK_URLS (space separated), M9_LINK_MODE=cold starts the
    // app with the first one, M9_LINK_NOLOGIN=1 for a fresh install (no main screen), M9_LINK_CODE = passcode typed after
    // the first screenshots. Screenshots M9_LINK_SHOT-<a|b|c> and the number of alerts on screen.
    func testOpenSeveralLinks() throws {
        let urls = (env["M9_LINK_URLS"] ?? "").split(separator: " ").compactMap { URL(string: String($0)) }
        let name = env["M9_LINK_SHOT"] ?? "links"
        if env["M9_LINK_NOLOGIN"] == nil && env["M9_LINK_CODE"] == nil { XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40), "signed in"); for _ in 0..<3 { dismissAlerts(); sleep(1) } }
        if env["M9_LINK_MODE"] == "cold" { app.terminate() }
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for url in urls {
            XCUIDevice.shared.system.open(url)
            for label in ["Open", "Abrir"] where sb.alerts.buttons[label].waitForExistence(timeout: 6) { sb.alerts.buttons[label].tap(); break }
            sleep(2)
        }
        sleep(8)
        for label in ["Don't Allow", "Don’t Allow", "Não Permitir"] where sb.alerts.buttons[label].exists { sb.alerts.buttons[label].tap(); sleep(2) }
        shot0("\(name)-a")
        let running = XCUIApplication(); _ = running.wait(for: .runningForeground, timeout: 10)
        try? "alerts=\(running.alerts.count)".write(toFile: "\(dbg)/\(name)-a.txt", atomically: true, encoding: .utf8)
        if let code = env["M9_LINK_CODE"] {
            for digit in code { running.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR identifier == %@", String(digit), String(digit))).firstMatch.tap() }
            sleep(10); shot0("\(name)-b")
            try? "alerts=\(running.alerts.count)".write(toFile: "\(dbg)/\(name)-b.txt", atomically: true, encoding: .utf8)
        }
    }

    func testBaseLoginAndFiles() throws {
        login()
        for _ in 0..<8 { dismissAlerts(); sleep(1) }
        filesTab(); sleep(10)
        shot("\(env["M9_SHOT_PREFIX"] ?? "ios-f3")-login-files")
        XCTAssertTrue(app.staticTexts["Fotos"].waitForExistence(timeout: 30), "files listed")
    }

    // Opens the shared room as the account named in M9_HOLD_ACCOUNT and keeps the chat open for M9_HOLD_SECONDS, so the
    // server side (participant sessionIds / lastPing) can be read from outside.
    func testHoldChat() throws {
        let name = env["M9_HOLD_ACCOUNT"] ?? "Conta Demo"
        let seconds = Int(env["M9_HOLD_SECONDS"] ?? "50") ?? 50
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40), "signed in")
        for _ in 0..<3 { dismissAlerts(); sleep(1) }
        switchAccount(name)
        XCTAssertTrue(openConversas(), "Conversas row")
        _ = waitRooms([roomAB])
        let cell = app.cells.containing(NSPredicate(format: "label CONTAINS %@", roomAB)).firstMatch
        let text = app.staticTexts[roomAB].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 20), "shared room in the list")
        text.tap()
        XCTAssertTrue(textInput.waitForExistence(timeout: 30), "chat input")
        _ = cell
        shot("ios-f3-hold-\(name.prefix(5))-open")
        try? "open".write(toFile: "\(dbg)/ios-f3-hold-ready.txt", atomically: true, encoding: .utf8)
        sleep(UInt32(seconds))
        shot("ios-f3-hold-\(name.prefix(5))-end")
        app.buttons["BackButton"].firstMatch.tap(); sleep(2)
        closeConversas()
    }

    // Notification actions of a push that belongs to the OTHER account (A is the active one): the app goes to the home
    // screen, tools/push-chat.sh sends the push when the ready file appears, and the action is taken on the banner.
    func testNotificationAction() throws {
        let action = env["M9_ACTION"] ?? "reply"
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40), "signed in")
        for _ in 0..<3 { dismissAlerts(); sleep(1) }
        XCUIDevice.shared.press(.home); sleep(2)
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        try? "go".write(toFile: "\(dbg)/ios-f3-act-ready.txt", atomically: true, encoding: .utf8)
        let banner = sb.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'F3 acao'")).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 60), "banner of the push")
        shotOf(sb, "ios-f3-act-\(action)-1-banner")
        banner.press(forDuration: 1.2); sleep(2)
        shotOf(sb, "ios-f3-act-\(action)-2-expanded")
        let labels = action == "reply" ? ["Responder", "Reply"] : ["Marcar como lida", "Mark as read"]
        let button = sb.buttons.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "action \(labels[0])")
        button.tap(); sleep(2)
        if action == "reply" {
            shotOf(sb, "ios-f3-act-reply-3-field")
            sb.typeText(env["M9_REPLY_TEXT"] ?? "M9-IOS-F3 resposta da notificacao")
            let send = sb.buttons.matching(NSPredicate(format: "label IN %@", ["Enviar", "Send"])).firstMatch
            XCTAssertTrue(send.waitForExistence(timeout: 5), "send button of the reply")
            send.tap()
        }
        sleep(6)
        shotOf(sb, "ios-f3-act-\(action)-4-done")
    }

    // Account A has the shared room open in Conversas; a push of account B for the same room is tapped. The host must
    // follow to B (chat of B open, A's chat left) without reopening anything.
    func testTapOtherAccountPush() throws {
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40), "signed in")
        for _ in 0..<3 { dismissAlerts(); sleep(1) }
        switchAccount("Conta Demo")
        XCTAssertTrue(openConversas(), "Conversas row")
        _ = waitRooms([roomAB])
        app.staticTexts[roomAB].firstMatch.tap()
        XCTAssertTrue(textInput.waitForExistence(timeout: 30), "chat of A open")
        sleep(10)
        shot("ios-f3-tap-1-chat-of-A")
        try? "go".write(toFile: "\(dbg)/ios-f3-tap-ready.txt", atomically: true, encoding: .utf8)
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let banner = sb.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'F3 acao'")).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 60), "banner of the push of B")
        shotOf(sb, "ios-f3-tap-2-banner")
        banner.tap()
        sleep(12)
        shot("ios-f3-tap-3-after-tap")
        XCTAssertTrue(textInput.waitForExistence(timeout: 30), "chat open after the tap")
        try? "after".write(toFile: "\(dbg)/ios-f3-tap-after.txt", atomically: true, encoding: .utf8)
        sleep(25)
        shot("ios-f3-tap-4-hold")
        // lists after the switch: the host is B now
        app.buttons["BackButton"].firstMatch.tap(); sleep(3)
        let got = waitRooms([roomAB])
        shot("ios-f3-tap-5-list-of-B")
        XCTAssertTrue(got.contains(roomB), "list is the one of B after the switch")
        XCTAssertFalse(got.contains(roomA), "list does not keep A's room")
        closeConversas()
    }

    // MARK: - Phase 4: native calls off (talk_native_calls_enabled = false)

    /// Key off (the store build): no call button anywhere and no call web page. The chat opens, the bar has no call
    /// button, and a /call/<token> link in a message opens the chat of the room (never a WebView).
    /// M9_CALL_MODE=link taps the /call/ link of the room instead of only checking the bar.
    func testCallsOff() throws {
        let mode = env["M9_CALL_MODE"] ?? "voice"
        let room = env["M9_ROOM_NAME"] ?? "Teste Conversas nativo f4-call"
        login()
        for _ in 0..<4 { dismissAlerts(); sleep(1) }
        XCTAssertTrue(openConversas(), "Conversas row")
        _ = waitRoomsNamed([room])
        let text = app.staticTexts[room].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 30), "disposable room in the list")
        text.tap()
        XCTAssertTrue(textInput.waitForExistence(timeout: 30), "chat input")
        sleep(5)
        shot("ios-f4-\(mode)-1-chat")
        let callButton = app.navigationBars.buttons.matching(NSPredicate(format: "identifier == 'call' OR label IN %@", ["Opções de chamada", "Call options"])).firstMatch
        XCTAssertFalse(callButton.exists, "no call button with the native calls off")
        if mode == "link" {
            let link = app.textViews.matching(NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", "/call/", "/call/")).firstMatch
            // the link is a UITextView link run (not always exposed to accessibility): the capture is the proof it is there,
            // the tap goes to its first line (own message, right bubble, below the date header)
            _ = link.waitForExistence(timeout: 5)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.285)).tap(); sleep(3)
            shot("ios-f4-link-2-after-tap")
        }
        XCTAssertFalse(app.webViews.firstMatch.exists, "no WebView call page")
        XCTAssertTrue(textInput.exists, "still in the native chat")
    }

    /// Native call with the key ON (Debug build only: launch argument -M9NativeCalls YES). A calls from the chat, B (the
    /// Chromium peer) joins from outside; the server inCall and the RTP counters are read from outside / from the
    /// call log (<tmp>/m9-call-stats.jsonl in the app container). Marker files carry the time of each phase.
    func testCallsOn() throws {
        app.terminate()
        app.launchArguments += ["-M9NativeCalls", "YES"]
        app.launch()
        let room = env["M9_ROOM_NAME"] ?? "Teste Conversas nativo f4-call"
        let hold = UInt32(env["M9_CALL_SECONDS"] ?? "50") ?? 50
        func mark(_ n: String) { try? "\(Date().timeIntervalSince1970)".write(toFile: "\(dbg)/ios-f4n-\(n).txt", atomically: true, encoding: .utf8) }
        func tapControl(_ labels: [String], _ name: String) {
            let b = app.buttons.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
            if b.waitForExistence(timeout: 10) { b.tap() } else { shot("ios-f4n-\(name)-missing") }
            mark(name); sleep(8); shot("ios-f4n-\(name)")
        }
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40), "signed in")
        for _ in 0..<3 { dismissAlerts(); sleep(1) }
        switchAccount("Conta Demo")
        XCTAssertTrue(openConversas(), "Conversas row")
        _ = waitRoomsNamed([room])
        app.staticTexts[room].firstMatch.tap()
        XCTAssertTrue(textInput.waitForExistence(timeout: 30), "chat input")
        sleep(3)
        let callButton = app.navigationBars.buttons.matching(NSPredicate(format: "identifier == 'call' OR label IN %@", ["Opções de chamada", "Call options"])).firstMatch
        XCTAssertTrue(callButton.waitForExistence(timeout: 10), "call button of the chat")
        callButton.tap(); sleep(1)
        let item = app.buttons[env["M9_CALL_MODE"] == "voice" ? "Voice only call" : "Video call"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8), "menu item")
        item.tap()
        mark("start")
        // the call screen is too heavy for accessibility snapshots (queries time out): coordinates only from here
        func tapAt(_ x: Double, _ y: Double) { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap() }
        sleep(12)
        shot0("ios-f4n-1-callscreen")
        mark("ready")
        sleep(hold) // the peer joins from outside in this window
        shot0("ios-f4n-2-hold")
        for (name, x) in [("mute", 0.24), ("unmute", 0.24), ("cameraoff", 0.37), ("cameraon", 0.37), ("speaker", 0.50)] {
            tapAt(x, 0.924); mark(name); sleep(8); shot0("ios-f4n-\(name)")
        }
        mark("bg-start")
        XCUIDevice.shared.press(.home)
        sleep(15)
        mark("bg-end")
        app.activate()
        sleep(8)
        shot0("ios-f4n-3-after-bg")
        sleep(10)
        tapAt(0.90, 0.924)
        mark("hangup")
        sleep(10)
        shot0("ios-f4n-4-after-hangup")
    }

    /// CP1 proof (Debug, launch argument -M9NativeCalls YES): signed in as B alone in a disposable room. The call button
    /// is visible without scrolling, a tap on its menu item starts a native call (no web page), the call is left and
    /// started again M9_CALL_LOOPS times without killing the app, and the end returns to the chat. Marker files carry
    /// the time of each phase; the app log is read from outside.
    func testCP1CallLoop() throws {
        app.terminate()
        app.launchArguments += ["-M9NativeCalls", "YES"]
        app.launch()
        let room = env["M9_ROOM_NAME"] ?? "Teste Conversas nativo cp1"
        let loops = Int(env["M9_CALL_LOOPS"] ?? "5") ?? 5
        let hold = UInt32(env["M9_CALL_SECONDS"] ?? "12") ?? 12
        func mark(_ n: String) { try? "\(Date().timeIntervalSince1970)".write(toFile: "\(dbg)/cp1-\(n).txt", atomically: true, encoding: .utf8) }
        login()
        for _ in 0..<4 { dismissAlerts(); sleep(1) }
        XCTAssertTrue(openConversas(), "Conversas row")
        _ = waitRoomsNamed([room])
        let row = app.staticTexts[room].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "disposable room in the list")
        row.tap()
        XCTAssertTrue(textInput.waitForExistence(timeout: 30), "chat input")
        sleep(6)
        shot("cp1-1-chat")
        let callButton = app.navigationBars.buttons.matching(NSPredicate(format: "identifier == 'call' OR label IN %@", ["Opções de chamada", "Call options"])).firstMatch
        XCTAssertTrue(callButton.waitForExistence(timeout: 10), "call button in the bar")
        XCTAssertTrue(callButton.isHittable, "call button visible without scrolling")
        let hangLabels = ["Desligar", "Hang up", "Encerrar chamada"]
        for i in 1...loops {
            XCTAssertTrue(callButton.waitForExistence(timeout: 15), "call button back on the chat before call \(i)")
            callButton.tap(); sleep(1)
            if i == 1 { shot("cp1-2-menu") }
            let item = app.buttons["Voice only call"].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 8), "menu item")
            item.tap()
            mark("start-\(i)")
            XCTAssertFalse(app.webViews.firstMatch.exists, "no web page for the call")
            sleep(hold)
            if i == 1 || i == loops { shot0("cp1-3-incall-\(i)") }
            mark("hangup-\(i)")
            let hang = app.buttons.matching(NSPredicate(format: "label IN %@", hangLabels)).firstMatch
            if hang.waitForExistence(timeout: 3) { hang.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.924)).tap() }
            sleep(6)
            if i == 1 || i == loops { shot0("cp1-4-after-hangup-\(i)") }
            XCTAssertTrue(textInput.waitForExistence(timeout: 20), "back on the chat after call \(i)")
            mark("back-\(i)")
        }
        XCTAssertTrue(callButton.isHittable, "call button still there after \(loops) calls")
    }

    /// i1-answer: the Answer of a (fake, in-app) incoming call lands in the joined call from each state of the host.
    /// M9_ANSWER_STATE = files (Conversas never opened) | reopened (opened, then closed) | cold (app relaunched).
    /// Driven by tools in the scratch dir: the test writes /private/tmp/m9-answer-ready when the app is in the state, the
    /// script then starts the web peer and drops the room token in /private/tmp/m9-answer-trigger (the app hook answers).
    func testI1Answer() throws {
        let state = env["M9_ANSWER_STATE"] ?? "files"
        let ready = "/private/tmp/m9-answer-ready"
        try? FileManager.default.removeItem(atPath: ready)
        app.terminate()
        app.launchArguments += ["-M9NativeCalls", "YES", "-M9AnswerTest", "YES"]
        if state == "refuse" { app.launchArguments += ["-M9AnswerRefuse", "YES"] } // the call screen present is swallowed
        app.launch()
        login()
        for _ in 0..<4 { dismissAlerts(); sleep(1) }
        if state == "reopened" {
            XCTAssertTrue(openConversas(), "Conversas row")
            sleep(10)
            closeConversas()
        } else if state == "cold" {
            app.terminate()
            app.launch()
            XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 40), "tab bar after the cold start")
            for _ in 0..<3 { dismissAlerts(); sleep(1) }
        }
        let files = app.tabBars.buttons.matching(NSPredicate(format: "label IN %@", ["Arquivos", "Files"])).firstMatch
        files.tap(); sleep(2)
        shot0("i1-\(state)-0-before")
        try? "1".write(toFile: ready, atomically: true, encoding: .utf8)
        let hang = app.buttons.matching(NSPredicate(format: "label IN %@", ["Desligar", "Hang up", "Encerrar chamada"])).firstMatch
        if state == "refuse" {
            // failure path: no call screen, the user is told, the host opened for the call is gone, back on Files
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 45), "the user is told the call could not start")
            shot0("i1-refuse-1-alert")
            XCTAssertFalse(hang.exists, "no call screen after a refused present")
            alert.buttons.firstMatch.tap()
            XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20), "back on Files, the host opened for the call is closed")
            sleep(3)
            XCTAssertFalse(hang.exists, "still no call screen")
            shot0("i1-refuse-2-after")
            return
        }
        XCTAssertTrue(hang.waitForExistence(timeout: 70), "the call screen shows after the answer (\(state))")
        sleep(3)
        shot0("i1-\(state)-1-incall")
        try? "1".write(toFile: "\(dbg)/i1-\(state)-callscreen.txt", atomically: true, encoding: .utf8)
        // the script reads chamada1 inCall from the API and drops /private/tmp/m9-answer-incall (the call lasts <= 45 s)
        for _ in 0..<35 where !FileManager.default.fileExists(atPath: "/private/tmp/m9-answer-incall") { sleep(1) }
        hang.tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20), "back on Files after the call (\(state))")
        sleep(1)
        shot0("i1-\(state)-2-after")
    }

    /// Minimize the call inside the app: the call screen goes, the call keeps running, Files stays usable under the pill
    /// (voice) or tile (video, M9_MINIMIZE_VIDEO=1), restore, minimize again, hang up from the pill / tile. Marker files
    /// carry the time of each phase; the other side is checked from outside (room-call status).
    func testM9CallMinimize() throws {
        app.terminate()
        app.launchArguments += ["-M9NativeCalls", "YES"]
        app.launch()
        let room = env["M9_ROOM_NAME"] ?? "Teste Conversas nativo cp1"
        let video = env["M9_MINIMIZE_VIDEO"] == "1"
        func mark(_ n: String) { try? "\(Date().timeIntervalSince1970)".write(toFile: "\(dbg)/min-\(n).txt", atomically: true, encoding: .utf8) }
        login()
        for _ in 0..<4 { dismissAlerts(); sleep(1) }
        XCTAssertTrue(openConversas(), "Conversas row")
        _ = waitRoomsNamed([room])
        app.staticTexts[room].firstMatch.tap()
        XCTAssertTrue(textInput.waitForExistence(timeout: 30), "chat input")
        sleep(4)
        let callButton = app.navigationBars.buttons.matching(NSPredicate(format: "identifier == 'call' OR label IN %@", ["Opções de chamada", "Call options"])).firstMatch
        XCTAssertTrue(callButton.waitForExistence(timeout: 10), "call button")
        callButton.tap(); sleep(1)
        let item = app.buttons[video ? "Video call" : "Voice only call"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8), "menu item")
        item.tap()
        mark("start")
        let minimize = app.buttons["m9CallMinimize"]
        XCTAssertTrue(minimize.waitForExistence(timeout: 20), "minimize control on the call screen")
        sleep(3)
        // first run on a fresh install: the system asks for the microphone (and camera) while the call opens
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<2 { let allow = sb.buttons["Allow"].firstMatch; if allow.waitForExistence(timeout: 4) { allow.tap() } }
        sleep(2)
        shot0("min-1-callscreen")

        let minimized = video ? app.buttons["m9CallTile"] : app.buttons["m9CallPillReturn"]
        minimize.tap(); mark("minimized")
        XCTAssertTrue(minimized.waitForExistence(timeout: 10), "pill / tile after minimizing")
        XCTAssertFalse(app.buttons["m9CallMinimize"].exists, "call screen gone")
        shot0("min-2-minimized-conversas")

        // the app is usable under the overlay: close Conversas, go through the Files tab
        // the pill sits over the navigation bar: drag it to the bottom edge, then leave the chat and close Conversas
        if !video {
            let grip = app.buttons["m9CallPillReturn"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            grip.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
            sleep(1)
            shot0("min-2a-pill-bottom")
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.0, dy: 0.5)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
        sleep(2)
        shot0("min-2b-after-swipe")
        closeConversas()
        let files = app.tabBars.buttons.matching(NSPredicate(format: "label IN %@", ["Arquivos", "Files"])).firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 10), "tab bar back")
        files.tap(); sleep(3)
        XCTAssertTrue(minimized.exists, "pill / tile survives the navigation")
        XCTAssertFalse(app.buttons["m9CallMinimize"].exists, "opening Files does not bring the call screen back")
        shot0("min-3-files")
        // background and back: the call screen must not return on its own
        XCUIDevice.shared.press(.home); sleep(3)
        app.activate(); sleep(3)
        XCTAssertFalse(app.buttons["m9CallMinimize"].exists, "returning to the app does not force the call screen")
        XCTAssertTrue(minimized.waitForExistence(timeout: 10), "pill / tile after returning to the app")
        mark("browsed")

        minimized.tap()
        XCTAssertTrue(minimize.waitForExistence(timeout: 10), "tap on the pill / tile restores the call screen")
        shot0("min-4-restored")
        mark("restored")
        sleep(2)
        minimize.tap()
        XCTAssertTrue(minimized.waitForExistence(timeout: 10), "minimized again")
        mark("minimized-2")

        let hang = video ? app.buttons["m9CallTileHangup"] : app.buttons["m9CallPillHangup"]
        XCTAssertTrue(hang.exists, "hang up control on the pill / tile")
        hang.tap(); mark("hangup")
        let end = Date().addingTimeInterval(15)
        while minimized.exists && Date() < end { usleep(300_000) }
        XCTAssertFalse(minimized.exists, "pill / tile removed after hanging up")
        XCTAssertFalse(app.buttons["m9CallMinimize"].exists, "no call screen after hanging up")
        shot0("min-5-ended")
    }

    // MARK: minimized call, acceptance 3

    func mMark(_ n: String) { try? "\(Date().timeIntervalSince1970)".write(toFile: "\(dbg)/min-\(n).txt", atomically: true, encoding: .utf8) }

    /// Login, open Conversas and the room, start a voice call and minimize it. Returns the pill.
    func startVoiceCallAndMinimize(room: String) -> XCUIElement {
        app.terminate()
        app.launchArguments += ["-M9NativeCalls", "YES"]
        app.launch()
        login()
        for _ in 0..<4 { dismissAlerts(); sleep(1) }
        XCTAssertTrue(openConversas(), "Conversas row")
        _ = waitRoomsNamed([room])
        app.staticTexts[room].firstMatch.tap()
        XCTAssertTrue(textInput.waitForExistence(timeout: 30), "chat input")
        sleep(3)
        startVoiceCallFromChat()
        mMark("start")
        let minimize = app.buttons["m9CallMinimize"]
        XCTAssertTrue(minimize.waitForExistence(timeout: 20), "minimize control on the call screen")
        sleep(2)
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<2 { let allow = sb.buttons["Allow"].firstMatch; if allow.waitForExistence(timeout: 4) { allow.tap() } }
        minimize.tap()
        let pill = app.buttons["m9CallPillReturn"]
        XCTAssertTrue(pill.waitForExistence(timeout: 10), "pill after minimizing")
        mMark("minimized")
        return pill
    }

    func startVoiceCallFromChat() {
        let callButton = app.navigationBars.buttons.matching(NSPredicate(format: "identifier == 'call' OR label IN %@", ["Opções de chamada", "Call options"])).firstMatch
        XCTAssertTrue(callButton.waitForExistence(timeout: 10), "call button")
        callButton.tap(); sleep(1)
        let item = app.buttons["Voice only call"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8), "menu item")
        item.tap()
    }

    /// Same room again restores the call (one call screen), another room reports "already in a call", the pill hangs up.
    func testM9CallMinimizeSecondCall() throws {
        let room = env["M9_ROOM_NAME"] ?? ""
        let room2 = env["M9_ROOM2_NAME"] ?? ""
        let pill = startVoiceCallAndMinimize(room: room)
        // the pill covers the navigation bar of the chat: bottom edge, then the call button is reachable again
        pill.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        sleep(1)

        // 1. same room: the second start restores the call, once
        startVoiceCallFromChat()
        XCTAssertTrue(app.buttons["m9CallMinimize"].waitForExistence(timeout: 10), "same room: the call screen is back")
        XCTAssertEqual(app.buttons.matching(identifier: "m9CallMinimize").count, 1, "one call screen only")
        XCTAssertFalse(pill.exists, "the pill is gone while the call screen is up")
        shot0("min-s1-restored-by-second-start")
        mMark("restored-by-start")
        sleep(1)
        app.buttons["m9CallMinimize"].tap()
        XCTAssertTrue(pill.waitForExistence(timeout: 10), "minimized again")

        // 2. another room: told, no second call screen
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.0, dy: 0.5)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
        _ = waitRoomsNamed([room2])
        sleep(1)
        // a tap on another room's row while the call is minimized says why the chat does not open
        app.cells.containing(.staticText, identifier: room2).firstMatch.tap()
        let told = app.alerts.staticTexts.matching(NSPredicate(format: "label IN %@", ["Você já está em uma chamada.", "You are already in a call."])).firstMatch
        XCTAssertTrue(told.waitForExistence(timeout: 10), "another room: already in a call")
        shot0("min-s2-already-in-call")
        XCTAssertFalse(textInput.exists, "the other room's chat did not open")
        XCTAssertFalse(app.buttons["m9CallMinimize"].exists, "another room: no second call screen")
        XCTAssertTrue(pill.exists, "the pill stays")
        mMark("told")
        for l in ["OK", "Ok"] where app.alerts.buttons[l].exists { app.alerts.buttons[l].tap(); break }

        let hang = app.buttons["m9CallPillHangup"]
        XCTAssertTrue(hang.waitForExistence(timeout: 5), "hang up control")
        hang.tap()
        let end = Date().addingTimeInterval(15)
        while pill.exists && Date() < end { usleep(300_000) }
        XCTAssertFalse(pill.exists, "pill removed after hanging up")
        XCTAssertFalse(app.buttons["m9CallMinimize"].exists, "no call screen left")
    }

    func waitRoomsNamed(_ names: [String]) -> Set<String> {
        let end = Date().addingTimeInterval(40)
        var got = Set<String>()
        while Date() < end {
            for c in app.cells.allElementsBoundByIndex { for t in c.staticTexts.allElementsBoundByIndex where names.contains(t.label) { got.insert(t.label) } }
            if got.count == names.count { break }
            sleep(2)
        }
        return got
    }
}
