#if DEBUG
import Foundation
import XCTest

/// Exercises local management through native controls in a fresh loopback-only
/// fixture. The HTTP audit is read-only; follows and history never write remotely.
@MainActor final class ManagementSelectionUITests: XCTestCase {
    func testFollowSelectionUsesTheCurrentQueryAndClearsAfterSuccessfulBulkActions() async throws {
        continueAfterFailure = false
        let fixture = try await launch(), app = fixture.app
        defer { attach(app, "follow-management-final"); app.terminate() }
        try await tap(app.tabBars.buttons["Follows"], "Follows", app)
        try await addFollow("Pick Alpha", expression: "tag_1 rating:s", app)
        try await addFollow("Pick Beta", expression: "tag_2 rating:s", kind: "Notify", app)
        try await addFollow("Keep Gamma", expression: "tag_3 rating:s", app)
        try await followFilter("Pick", app)
        XCTAssertFalse(row("Keep Gamma", app).exists)

        try await followOption("Select All", app)
        try await selected(2, app)
        attach(app, "follow-current-query-selected")
        try await followOption("Deselect All", app)
        try await noFollowSelection(app)
        try await tap(row("Pick Alpha", app), "select one after Deselect All", app)
        try await selected(1, app)
        XCTAssertFalse(app.navigationBars["Search"].exists, "Deselect All keeps native edit mode")
        try await followBulk("Notify", app)
        try await noFollowSelection(app)
        try await followOption("Done", app)
        try await assertFollowKind("Pick Alpha", kind: "Notify", app)

        try await followOption("Select All", app)
        try await selected(2, app)
        try await followBulk("Bookmark", app)
        try await noFollowSelection(app)
        try await wait("converted expressions leave the subscription query", app) {
            !row("Pick Alpha", app).exists && !row("Pick Beta", app).exists
        }
        try await tap(app.tabBars.buttons["Library"], "Library", app)
        try await tap(app.buttons["Bookmarks"].firstMatch, "Bookmarks", app)
        try await wait("both converted bookmarks remain", app) { row("Pick Alpha", app).exists && row("Pick Beta", app).exists }
        try await followOption("Select All", app)
        try await selected(2, app)
        try await followBulk("Subscribe", app)
        try await noFollowSelection(app)
        try await wait("bookmarks converted back to subscriptions", app) { app.staticTexts["No bookmarks"].exists }

        try await tap(app.tabBars.buttons["Follows"], "return to filtered subscriptions", app)
        try await wait("subscription query restored", app) { row("Pick Alpha", app).exists && row("Pick Beta", app).exists }
        try await tap(row("Pick Alpha", app), "select read subset", app)
        try await selected(1, app)
        try await followBulk("Mark as read", app)
        try await noFollowSelection(app)
        XCTAssertTrue(row("Pick Alpha", app).exists)
        XCTAssertTrue(row("Pick Beta", app).exists)

        try await tap(row("Pick Alpha", app), "select before changing filter", app)
        try await selected(1, app)
        try await followFilter("Keep", app)
        try await noFollowSelection(app)
        try await wait("only the new query is visible", app) { row("Keep Gamma", app).exists && !row("Pick Alpha", app).exists }
        try await followOption("Select All", app)
        try await selected(1, app)
        try await followBulk("Delete", app)
        try await noFollowSelection(app)
        try await followFilter("", app)
        try await wait("filtered batch preserves the hidden subscriptions", app) {
            row("Pick Alpha", app).exists && row("Pick Beta", app).exists && !row("Keep Gamma", app).exists
        }
        try await assertNoMutations(fixture.namespace)
    }

    func testHistoryFilterClearsThePreviousSelectionAndSelectAllDeletesOnlyCurrentRows() async throws {
        continueAfterFailure = false
        let fixture = try await launch(), app = fixture.app
        defer { attach(app, "history-management-final"); app.terminate() }
        let firstQuery = "tag_1 rating:s", secondQuery = "tag_2 rating:s"
        let firstLink = try searchLink(firstQuery), secondLink = try searchLink(secondQuery)
        try await tap(app.tabBars.buttons["Follows"], "Follows", app)
        try await addFollow("History First", expression: firstQuery, app)
        try await addFollow("History Second", expression: secondQuery, app)
        for title in ["History First", "History Second"] {
            try await tap(row(title, app), "visit " + title, app)
            try await wait("saved search loads and records history", app) {
                app.navigationBars["Search"].isHittable && tile(1000, app).isHittable
            }
            try await tap(app.navigationBars["Search"].buttons.element(boundBy: 0), "return from saved search", app)
            try await wait("back in subscriptions", app) { row(title, app).isHittable }
        }
        try await tap(app.tabBars.buttons["Library"], "Library", app)
        try await tap(app.buttons["History"].firstMatch, "History", app)
        try await wait("both query visits recorded", app) { row(firstLink, app).exists && row(secondLink, app).exists }
        try await historyFilter("tag_1", app)
        try await wait("first history query", app) { row(firstLink, app).exists && !row(secondLink, app).exists }
        try await historyOption("Select All", app)
        try await wait("history batch selected", app) { app.buttons["Delete selected"].isHittable }
        attach(app, "history-current-query-selected")
        try await historyOption("Deselect All", app)
        try await wait("history batch deselected", app) { !app.buttons["Delete selected"].exists }
        try await tap(row(firstLink, app), "select first query after Deselect All", app)
        try await wait("native History edit mode retains row selection", app) { app.buttons["Delete selected"].isHittable }
        XCTAssertFalse(app.navigationBars["Search"].exists)

        try await historyFilter("tag_2", app)
        try await wait("filter change clears hidden prior selection", app) {
            !app.buttons["Delete selected"].exists && row(secondLink, app).exists && !row(firstLink, app).exists
        }
        try await historyOption("Select All", app)
        try await tap(app.buttons["Delete selected"], "delete only second query", app)
        try await wait("current query is empty after delete", app) { app.staticTexts["No history"].exists && !app.buttons["Delete selected"].exists }
        try await historyFilter("", app)
        try await wait("previously hidden entry survives the new batch", app) { row(firstLink, app).exists && !row(secondLink, app).exists }
        try await assertNoMutations(fixture.namespace)
    }

    private struct Fixture {
        let id: UUID
        let app: XCUIApplication
        var namespace: String { "xcui-" + id.uuidString.lowercased() }
    }
    private func launch() async throws -> Fixture {
        let fixture = Fixture(id: UUID(), app: XCUIApplication(bundleIdentifier: "me.alexsyw.e1547"))
        fixture.app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", fixture.id.uuidString,
                                      "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        fixture.app.launch()
        do { try await wait("isolated Browse", fixture.app) { tile(1000, fixture.app).isHittable } }
        catch { fixture.app.terminate(); throw error }
        let manifest = XCTAttachment(string: "Fixture: \(fixture.namespace)\nNative local follow/history controls only; loopback reads; no remote writes.")
        manifest.name = "management-selection-fixture"; manifest.lifetime = .keepAlways; add(manifest)
        return fixture
    }
    private func addFollow(_ title: String, expression: String, kind: String = "Subscribe", _ app: XCUIApplication) async throws {
        try await tap(app.buttons["Add expression"].firstMatch, "add follow", app)
        try await tap(app.textFields["Tags or search expression"].firstMatch, "expression", app)
        app.textFields["Tags or search expression"].firstMatch.typeText(expression)
        try await tap(app.textFields["Title"].firstMatch, "follow title", app)
        app.textFields["Title"].firstMatch.typeText(title)
        if kind != "Subscribe" {
            try await tap(app.buttons["Type, Subscribe"].firstMatch, "follow type", app)
            try await tap(app.buttons[kind].firstMatch, "choose " + kind, app)
        }
        try await tap(app.buttons["Save"].firstMatch, "save local follow", app)
        try await wait("saved " + title, app) { !app.navigationBars["Add expression"].exists && row(title, app).exists }
    }
    private func assertFollowKind(_ title: String, kind: String, _ app: XCUIApplication) async throws {
        row(title, app).press(forDuration: 1)
        try await tap(app.buttons["Edit"].firstMatch, "inspect saved type", app)
        try await wait("saved follow type", app) { app.navigationBars["Edit follow"].isHittable && app.buttons["Type, " + kind].exists }
        try await tap(app.navigationBars["Edit follow"].buttons["Cancel"], "close type inspection", app)
        try await wait("type inspection dismissed", app) { !app.navigationBars["Edit follow"].exists }
    }
    private func followOption(_ action: String, _ app: XCUIApplication) async throws {
        try await openOptions("follow.options", action: action, app)
        try await tap(app.buttons[action].firstMatch, action, app)
    }
    private func historyOption(_ action: String, _ app: XCUIApplication) async throws {
        try await openOptions("history.options", action: action, app)
        try await tap(app.buttons[action].firstMatch, action, app)
    }
    private func openOptions(_ identifier: String, action: String, _ app: XCUIApplication) async throws {
        let options = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        // iOS 18 exposes this visible native Menu through a non-hittable AX
        // wrapper. Match the established Topic menu check, then prove it opens.
        try await wait("management options frame", app) {
            options.exists && !options.frame.isEmpty &&
                app.navigationBars.allElementsBoundByIndex.contains { $0.isHittable && $0.frame.contains(options.frame) }
        }
        options.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        try await wait("management options opened", app) { app.buttons[action].firstMatch.isHittable }
    }
    private func followBulk(_ action: String, _ app: XCUIApplication) async throws {
        try await tap(app.buttons["Selected expressions"], "selected expressions", app)
        try await tap(app.buttons[action].firstMatch, action, app)
    }
    private func selected(_ count: Int, _ app: XCUIApplication) async throws {
        try await wait("exact selected follow count", app) { app.staticTexts["\(count) selected"].exists && app.buttons["Selected expressions"].exists }
    }
    private func noFollowSelection(_ app: XCUIApplication) async throws {
        try await wait("successful batch clears follow selection", app) { !app.buttons["Selected expressions"].exists }
    }
    private func followFilter(_ title: String, _ app: XCUIApplication) async throws {
        try await followOption("Search options", app)
        try await replace(app.textFields["Title"].firstMatch, with: title, app)
        try await tap(app.navigationBars["Search options"].buttons["Done"], "apply title filter", app)
        try await wait("follow filters dismissed", app) { !app.navigationBars["Search options"].exists }
    }
    private func historyFilter(_ link: String, _ app: XCUIApplication) async throws {
        try await tap(app.buttons["Search options"].firstMatch, "history filters", app)
        try await replace(app.textFields["Link"].firstMatch, with: link, app)
        try await tap(app.navigationBars["Search options"].buttons["Done"], "apply history filter", app)
        try await wait("history filters dismissed", app) { !app.navigationBars["Search options"].exists }
    }
    private func replace(_ field: XCUIElement, with value: String, _ app: XCUIApplication) async throws {
        try await tap(field, "edit filter", app)
        try await stableInput(field, app)
        let old = field.value as? String ?? ""
        if !old.isEmpty && old != field.placeholderValue {
            func spellingSelection() -> Bool {
                old.rangeOfCharacter(from: .whitespacesAndNewlines) == nil && app.menuItems["No Replacements Found"].firstMatch.exists
            }
            if !spellingSelection() {
                field.press(forDuration: 1)
                if !app.menuItems["Select All"].firstMatch.exists && !app.buttons["Select All"].firstMatch.exists && !spellingSelection() {
                    // A native long-press may only position the caret. Once the
                    // input has settled, tap that same point to open its edit menu.
                    try await stableInput(field, app)
                    if !app.menuItems["Select All"].firstMatch.exists && !app.buttons["Select All"].firstMatch.exists && !spellingSelection() {
                        field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                    }
                }
            }
            try await wait("native filter selection menu", app) {
                app.menuItems["Select All"].firstMatch.isHittable || app.buttons["Select All"].firstMatch.isHittable || spellingSelection()
            }
            if app.menuItems["Select All"].firstMatch.isHittable || app.buttons["Select All"].firstMatch.isHittable {
                let selectAll = app.menuItems["Select All"].firstMatch.isHittable ? app.menuItems["Select All"].firstMatch : app.buttons["Select All"].firstMatch
                try await tap(selectAll, "select filter text", app)
                field.typeText(value.isEmpty ? XCUIKeyboardKey.delete.rawValue : value)
            } else {
                // Recorded iOS 18 behavior for the single word "Pick": the
                // spelling popup owns a full-word selection instead of Select
                // All. One native Delete must prove the entire field is empty.
                field.typeText(XCUIKeyboardKey.delete.rawValue)
                try await wait("selected spelling word clears the entire filter", app) {
                    field.exists && ((field.value as? String)?.isEmpty == true || field.value as? String == field.placeholderValue)
                }
                if !value.isEmpty { field.typeText(value) }
            }
        } else if !value.isEmpty { field.typeText(value) }
        try await wait("exact filter value", app) {
            field.exists && (field.value as? String == value || value.isEmpty && field.value as? String == field.placeholderValue)
        }
    }
    private func stableInput(_ field: XCUIElement, _ app: XCUIApplication) async throws {
        var lastFrame: CGRect?, lastKeyboard: CGRect?, stableSince: Date?
        try await wait("stable filter input", app) {
            let keyboard = app.keyboards.firstMatch
            let keyboardFrame = keyboard.isHittable ? keyboard.frame : .zero
            let frame = field.frame
            guard field.exists, field.isHittable, !frame.isEmpty,
                  keyboardFrame.isEmpty || frame.maxY < keyboardFrame.minY else { stableSince = nil; return false }
            if lastFrame != frame || lastKeyboard != keyboardFrame {
                lastFrame = frame; lastKeyboard = keyboardFrame; stableSince = Date(); return false
            }
            guard let stableSince else { stableSince = Date(); return false }
            return Date().timeIntervalSince(stableSince) >= 0.4
        }
    }
    private func row(_ title: String, _ app: XCUIApplication) -> XCUIElement {
        app.cells.containing(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }
    private func tile(_ id: Int, _ app: XCUIApplication) -> XCUIElement {
        let digits = String(id), grouped = String(digits.dropLast(3)) + "[,\u{00a0}\u{202f} ]?" + String(digits.suffix(3))
        return app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post " + grouped)).firstMatch
    }
    private func searchLink(_ expression: String) throws -> String {
        var components = URLComponents(); components.path = "/posts"; components.queryItems = [URLQueryItem(name: "tags", value: expression)]
        return try XCTUnwrap(components.string)
    }
    private func tap(_ element: XCUIElement, _ name: String, _ app: XCUIApplication) async throws {
        try await wait(name, app) { element.exists && element.isEnabled && element.isHittable }
        element.tap()
    }
    private func wait(_ name: String, _ app: XCUIApplication, condition: () -> Bool) async throws {
        let until = Date().addingTimeInterval(20)
        while Date() < until {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        attach(app, "failure-" + name)
        XCTFail("Timed out waiting for " + name); throw Failure.timeout
    }
    private func attach(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
        let tree = XCTAttachment(string: app.debugDescription); tree.name = name + "-tree"; tree.lifetime = .keepAlways; add(tree)
    }
    private func assertNoMutations(_ namespace: String) async throws {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:18087/__mutations")!)
        request.timeoutInterval = 10
        request.setValue(namespace, forHTTPHeaderField: "X-Fixture-Session")
        request.setValue("workflow", forHTTPHeaderField: "X-Fixture-Data")
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        let client = URLSession(configuration: config, delegate: ManagementSelectionNoRedirects(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let (data, response) = try await client.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(response.url?.host, "127.0.0.1"); XCTAssertEqual(response.url?.port, 18087)
        XCTAssertTrue(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]]).isEmpty)
        let audit = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        audit.name = "management-no-remote-mutations"; audit.lifetime = .keepAlways; add(audit)
    }
    private enum Failure: Error { case timeout }
}

private final class ManagementSelectionNoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}
#endif
