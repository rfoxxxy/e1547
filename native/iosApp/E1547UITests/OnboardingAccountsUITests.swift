#if DEBUG
import XCTest

/// Drives the product's onboarding and account editor. Each relaunch reuses only
/// a UUID-scoped fixture store; all configured hosts are the local fixture server.
@MainActor final class OnboardingAccountsUITests: XCTestCase {
    private let host = "http://127.0.0.1:18087"

    func testHomeQueriesRemainIsolatedAcrossAccountSwitchAndRelaunch() async throws {
        continueAfterFailure = false
        let fixture = launch(), app = fixture.app
        defer { attach(app, "account-home-queries-final"); app.terminate() }
        func query(_ expected: String) async throws {
            try await wait("account Home query: \(expected)", app) {
                app.buttons["browse.feed.home"].isSelected && app.searchFields.firstMatch.isHittable &&
                    app.searchFields.firstMatch.value as? String == expected
            }
        }
        func submit(_ value: String) async throws {
            let field = app.searchFields.firstMatch
            try await tap(field, "edit account Home query", app)
            if field.buttons["Clear text"].exists {
                try await tap(field.buttons["Clear text"], "clear account query", app)
            }
            field.typeText(value)
            try await tap(app.keyboards.buttons["Search"], "submit account Home query", app)
            try await wait("Home query committed", app) {
                !app.keyboards.firstMatch.isHittable && field.value as? String == value
            }
            let close = app.buttons["Close"].firstMatch.exists ? app.buttons["Close"].firstMatch : app.buttons["Cancel"].firstMatch
            try await tap(close, "finish committed search before opening Accounts", app)
            try await query(value)
        }
        try await browse(app)
        try await submit("id:1000")
        try await accounts(app)
        let second = try await addAccount(host: host, authenticated: true,
                                          headers: headers(fixture) + "\nX-Account: independent-home", app)
        try await connected(app)
        try await tap(app.buttons["Done"].firstMatch, "return to second account Home", app)
        try await wait("second account Home starts with its own empty query", app) {
            let value = app.searchFields.firstMatch.value as? String ?? "unexpected"
            return app.searchFields.firstMatch.isHittable && ["", "Search tags"].contains(value)
        }
        try await submit("id:1042")
        app.terminate(); app.launch()
        try await query("id:1042")
        try await accounts(app); try await connected(app)
        XCTAssertTrue(app.buttons[second].label.contains("Active account"))
        try await tap(row(fixture.id, app), "switch to first account", app)
        try await connected(app)
        try await tap(app.buttons["Done"].firstMatch, "return to first account Home", app)
        try await query("id:1000")
        app.terminate(); app.launch()
        try await query("id:1000")
        try await accounts(app); try await connected(app)
        XCTAssertTrue(row(fixture.id, app).label.contains("Active account"))
        XCTAssertEqual(rows(app).count, 2)
    }

    func testSkipKeepsGuestBrowsingAfterRelaunch() async throws {
        continueAfterFailure = false
        let fixture = launch(onboarding: true), app = fixture.app
        defer { attach(app, "onboarding-skip-final"); app.terminate() }
        try await wait("welcome", app) { app.navigationBars["Welcome"].isHittable }
        XCTAssertTrue(app.staticTexts["Welcome to e1547"].isHittable)
        XCTAssertFalse(app.buttons["onboarding.back"].exists)
        try await tap(app.buttons["Skip"].firstMatch, "Skip onboarding", app)
        try await browse(app)
        app.terminate(); app.launch()
        try await browse(app)
        XCTAssertFalse(app.navigationBars["Welcome"].exists)
        try await accounts(app)
        let guest = row(fixture.id, app)
        XCTAssertTrue(guest.label.contains("Guest"))
        XCTAssertTrue(guest.label.contains("Active account"))
        XCTAssertEqual(rows(app).count, 1)
    }

    func testNextBackAndGuestCompletionKeepThemeAfterRelaunch() async throws {
        continueAfterFailure = false
        let fixture = launch(onboarding: true), app = fixture.app
        defer { attach(app, "onboarding-theme-final"); app.terminate() }
        try await next(app)
        try await wait("appearance step", app) { app.navigationBars["Appearance"].isHittable }
        try await tap(app.buttons["Dark"].firstMatch, "choose Dark appearance", app)
        try await tap(app.buttons["onboarding.back"], "footer Back to Welcome", app)
        try await wait("Welcome after Back", app) { app.navigationBars["Welcome"].isHittable }
        try await next(app)
        try await wait("selected Dark appearance", app) { app.buttons["Dark"].firstMatch.isSelected }
        try await next(app)
        try await wait("account step", app) { app.navigationBars["Account"].isHittable }
        XCTAssertTrue(app.buttons["Skip"].firstMatch.isHittable)
        try await tap(app.buttons["onboarding.back"], "footer Back to Appearance", app)
        try await wait("appearance after Back", app) { app.navigationBars["Appearance"].isHittable }
        try await next(app)
        try await tap(app.buttons["onboarding.next"], "Start browsing as guest", app)
        try await browse(app)
        app.terminate(); app.launch()
        try await browse(app)
        XCTAssertFalse(app.navigationBars["Welcome"].exists)
        try await accounts(app)
        XCTAssertTrue(row(fixture.id, app).label.contains("Guest"))
        try await tap(app.buttons["Settings"].firstMatch, "Settings after relaunch", app)
        let theme = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Theme,")).firstMatch
        try await wait("persisted Dark theme", app) { theme.label.contains("Dark") || theme.value as? String == "Dark" }
    }

    func testConnectingAccountCompletesOnboardingAndSurvivesRelaunch() async throws {
        continueAfterFailure = false
        let fixture = launch(onboarding: true), app = fixture.app
        defer { attach(app, "onboarding-connected-final"); app.terminate() }
        try await next(app); try await next(app)
        try await tap(app.buttons["Connect an account"], "open onboarding account editor", app)
        try await wait("new account editor", app) { app.navigationBars["Add account"].isHittable }
        XCTAssertEqual(app.textFields["Site"].value as? String, "https://e926.net")
        try await toggleAuthentication(app)
        XCTAssertTrue(app.links["Where do I find my API key?"].exists || app.buttons["Where do I find my API key?"].exists)
        XCTAssertTrue(app.links["Create an account"].exists || app.buttons["Create an account"].exists)
        try await tap(app.buttons["Cancel"].firstMatch, "cancel onboarding editor", app)
        try await wait("cancel returns to account step", app) { app.navigationBars["Account"].isHittable }
        try await tap(app.buttons["Connect an account"], "reopen onboarding account editor", app)
        try await configureNewAccount(host: host, authenticated: true, headers: headers(fixture), app)
        try await tap(app.buttons["Save"].firstMatch, "save onboarding account", app)
        try await browse(app)
        XCTAssertFalse(app.buttons["Start browsing"].exists, "A successful account save completes onboarding")
        app.terminate(); app.launch()
        try await browse(app)
        try await accounts(app)
        try await connected(app)
        XCTAssertEqual(rows(app).count, 2)
        XCTAssertTrue(rows(app).contains { $0.label.contains("reader") && $0.label.contains("Active account") })
        XCTAssertTrue(row(fixture.id, app).label.contains("Guest"))
    }

    func testAccountEditorValidatesInputAndPreservesSecretsUntilExplicitlyChanged() async throws {
        continueAfterFailure = false
        let fixture = launch(), app = fixture.app
        defer { attach(app, "account-editor-final"); app.terminate() }
        try await browse(app); try await accounts(app); try await connected(app)
        try await edit(row(fixture.id, app), app)
        let site = app.textFields["Site"]
        XCTAssertFalse(site.isEnabled, "An existing account's host is immutable")
        XCTAssertEqual(site.value as? String, host)
        let original = try XCTUnwrap(app.textViews["Custom headers"].value as? String)
        XCTAssertTrue(original.contains("X-Fixture-Session: " + fixture.namespace))
        try await tap(app.buttons["Save"].firstMatch, "save with unchanged credentials", app)
        try await connected(app)
        try await edit(row(fixture.id, app), app)
        XCTAssertEqual(app.textViews["Custom headers"].value as? String, original)
        let edited = original + "\nX-Account: retained"
        try await replace(app.textViews["Custom headers"], with: edited, app)
        try await tap(app.buttons["Save"].firstMatch, "save headers with omitted API key", app)
        try await connected(app)
        try await edit(row(fixture.id, app), app)
        XCTAssertTrue((app.textViews["Custom headers"].value as? String)?.contains("X-Account: retained") == true)
        try await replace(app.textViews["Custom headers"], with: "X-Account: a\nx-account: b", app)
        try await tap(app.buttons["Save"].firstMatch, "reject case-insensitive duplicate header", app)
        try await headerError(app)
        try await replace(app.textViews["Custom headers"], with: "Host: forbidden", app)
        try await tap(app.buttons["Save"].firstMatch, "reject reserved transport header", app)
        try await headerError(app)
        try await tap(app.buttons["Cancel"].firstMatch, "discard invalid headers", app)
        try await connected(app)

        try await edit(row(fixture.id, app), app)
        try await enterAPIKey("invalid-fixture-key", existing: true, app)
        try await tap(app.buttons["Save"].firstMatch, "save explicit invalid key", app)
        try await wait("explicit replacement reaches transport", app) {
            app.staticTexts.matching(identifier: "Your login details were rejected. Edit the account to check its username and API key.").allElementsBoundByIndex.contains(where: \.isHittable)
        }
        try await edit(row(fixture.id, app), app)
        try await toggleAuthentication(app)
        try await tap(app.buttons["Save"].firstMatch, "save guest conversion", app)
        try await connected(app)
        XCTAssertTrue(row(fixture.id, app).label.contains("Guest"))
        try await edit(row(fixture.id, app), app)
        try await toggleAuthentication(app)
        XCTAssertFalse(app.buttons["Save"].firstMatch.isEnabled, "Authentication requires a username")
        try await tap(app.textFields["Username"], "enter username", app)
        app.textFields["Username"].typeText("reader")
        try await tap(app.buttons["Save"].firstMatch, "reject guest's absent API key", app)
        let credentialsError = app.staticTexts["Enter a username and API key."]
        try await reveal(credentialsError, app)
        try await wait("guest conversion removed the previous key", app) { credentialsError.isHittable }
        try await enterAPIKey("test-key", existing: true, app)
        try await tap(app.buttons["Save"].firstMatch, "save restored account", app)
        try await connected(app)
        app.terminate(); app.launch()
        try await browse(app); try await accounts(app); try await connected(app)
        try await edit(row(fixture.id, app), app)
        XCTAssertEqual(site.value as? String, host)
        XCTAssertTrue((app.textViews["Custom headers"].value as? String)?.contains("X-Account: retained") == true)
    }

    func testCreateSwitchAndRemoveKeepAccountsAndHostsIsolated() async throws {
        continueAfterFailure = false
        let fixture = launch(), app = fixture.app
        defer { attach(app, "accounts-isolation-final"); app.terminate() }
        try await browse(app); try await accounts(app); try await connected(app)
        try await tap(app.buttons["Add account"].firstMatch, "new account", app)
        try await replace(app.textFields["Site"], with: "not a valid host?query=yes", app)
        try await tap(app.buttons["Save"].firstMatch, "reject malformed host", app)
        let hostError = app.staticTexts["Enter a valid HTTP or HTTPS site address without a query or login details."]
        try await reveal(hostError, app)
        try await wait("host validation", app) { hostError.isHittable }
        try await tap(app.buttons["Cancel"].firstMatch, "cancel invalid account", app)
        XCTAssertEqual(rows(app).count, 1)

        let first = row(fixture.id, app).identifier
        let second = try await addAccount(host: host, authenticated: true, headers: headers(fixture) + "\nX-Account: second", app)
        try await connected(app)
        XCTAssertEqual(rows(app).count, 2)
        let otherHost = "http://localhost:18087"
        let third = try await addAccount(host: otherHost, authenticated: false, headers: headers(fixture) + "\nX-Account: third", app)
        try await connected(app)
        XCTAssertEqual(rows(app).count, 3)
        XCTAssertTrue(app.staticTexts[otherHost].exists)
        try await edit(app.buttons[third], app)
        XCTAssertFalse(app.textFields["Site"].isEnabled)
        XCTAssertEqual(app.textFields["Site"].value as? String, otherHost)
        XCTAssertTrue((app.textViews["Custom headers"].value as? String)?.contains("X-Account: third") == true)
        try await tap(app.buttons["Cancel"].firstMatch, "close guest inspection", app)
        try await tap(app.buttons[first], "switch back to first identity", app)
        try await connected(app)
        try await edit(app.buttons[first], app)
        XCTAssertFalse((app.textViews["Custom headers"].value as? String)?.contains("X-Account:") == true)
        try await tap(app.buttons["Cancel"].firstMatch, "close first identity", app)
        try await tap(app.buttons[second], "switch to second same-host identity", app)
        try await connected(app)
        try await edit(app.buttons[second], app)
        XCTAssertTrue((app.textViews["Custom headers"].value as? String)?.contains("X-Account: second") == true)
        try await tap(app.buttons["Cancel"].firstMatch, "close second identity", app)
        try await stable(app.buttons[third], "third identity after closing editor", app)
        app.buttons[third].press(forDuration: 1)
        try await tap(app.buttons["Remove account"].firstMatch, "request removal of third identity", app)
        try await tap(app.buttons["Remove account"].firstMatch, "confirm removal of third identity", app)
        try await wait("only chosen identity removed", app) { rows(app).count == 2 && !app.buttons[third].exists }
        XCTAssertTrue(app.buttons[second].label.contains("Active account"))
        app.terminate(); app.launch()
        try await browse(app); try await accounts(app); try await connected(app)
        XCTAssertEqual(rows(app).count, 2)
        XCTAssertTrue(app.buttons[first].exists)
        XCTAssertTrue(app.buttons[second].label.contains("Active account"))
        XCTAssertFalse(app.buttons[third].exists)
    }

    private struct Fixture { let app: XCUIApplication; let id: UUID; var namespace: String { "xcui-" + id.uuidString.lowercased() } }
    private func launch(onboarding: Bool = false) -> Fixture {
        let fixture = Fixture(app: XCUIApplication(bundleIdentifier: "me.alexsyw.e1547"), id: UUID())
        fixture.app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", fixture.id.uuidString,
            onboarding ? "--e1547-ui-onboarding" : "--e1547-ui-persistent", "--e1547-ui-queue",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        fixture.app.launch()
        let manifest = XCTAttachment(string: "Fixture: \(fixture.namespace)\nOnly loopback accounts and synthetic credentials.\nPersistent fixture store is reused for real app relaunch.")
        manifest.name = "onboarding-account-fixture"; manifest.lifetime = .keepAlways; add(manifest)
        return fixture
    }
    private func headers(_ fixture: Fixture) -> String {
        "X-Fixture-Session: \(fixture.namespace)\nX-Fixture-Data: workflow\nX-Fixture-Scenario: normal"
    }
    private func row(_ id: UUID, _ app: XCUIApplication) -> XCUIElement { app.buttons["identity.row." + id.uuidString] }
    private func rows(_ app: XCUIApplication) -> [XCUIElement] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "identity.row.")).allElementsBoundByIndex
    }
    private func next(_ app: XCUIApplication) async throws { try await tap(app.buttons["onboarding.next"], "onboarding Next", app) }
    private func browse(_ app: XCUIApplication) async throws {
        try await wait("guest or authenticated Browse", app) {
            app.tabBars.buttons["Browse"].isHittable && app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post 1[,\u{00a0}\u{202f} ]?000")).firstMatch.isHittable
        }
    }
    private func accounts(_ app: XCUIApplication) async throws { try await tap(app.buttons["Accounts"].firstMatch, "Accounts", app) }
    private func connected(_ app: XCUIApplication) async throws {
        try await wait("connected Accounts", app) { app.navigationBars["Accounts"].isHittable && !app.navigationBars["Edit account"].exists && !app.navigationBars["Add account"].exists && app.staticTexts["Connected"].isHittable }
    }
    private func edit(_ row: XCUIElement, _ app: XCUIApplication) async throws {
        try await wait("Accounts owns the presentation", app) {
            app.navigationBars["Accounts"].isHittable && !app.navigationBars["Edit account"].exists && !app.navigationBars["Add account"].exists
        }
        try await reveal(row, app)
        try await stable(row, "account row before context menu", app)
        row.press(forDuration: 1)
        try await tap(app.buttons["Edit account"].firstMatch, "Edit account", app)
        try await wait("loaded account editor", app) { app.navigationBars["Edit account"].isHittable && app.buttons["Save"].firstMatch.isEnabled }
    }
    private func configureNewAccount(host: String, authenticated: Bool, headers: String, _ app: XCUIApplication) async throws {
        try await replace(app.textFields["Site"], with: host, app)
        if authenticated {
            try await toggleAuthentication(app)
            XCTAssertFalse(app.buttons["Save"].firstMatch.isEnabled)
            try await tap(app.textFields["Username"], "new username", app)
            app.textFields["Username"].typeText("reader")
            try await enterAPIKey("test-key", existing: false, app)
        }
        try await replace(app.textViews["Custom headers"], with: headers, app)
    }
    private func addAccount(host: String, authenticated: Bool, headers: String, _ app: XCUIApplication) async throws -> String {
        let before = Set(rows(app).map(\.identifier))
        try await tap(app.buttons["Add account"].firstMatch, "Add account", app)
        try await configureNewAccount(host: host, authenticated: authenticated, headers: headers, app)
        try await tap(app.buttons["Save"].firstMatch, "save new identity", app)
        try await wait("new identity row", app) { rows(app).count == before.count + 1 }
        return try XCTUnwrap(rows(app).first { !before.contains($0.identifier) }?.identifier)
    }
    private func headerError(_ app: XCUIApplication) async throws {
        let error = app.staticTexts["Check the header names and values. Duplicate or reserved headers are not allowed."]
        try await reveal(error, app)
        try await wait("header validation", app) { error.isHittable }
        XCTAssertTrue(app.navigationBars["Edit account"].exists)
    }
    private func enterAPIKey(_ value: String, existing: Bool, _ app: XCUIApplication) async throws {
        let field = app.secureTextFields[existing ? "API key (leave blank to keep)" : "API key"]
        try await reveal(field, app)
        try await tap(field, "synthetic API key", app)
        // The API-key field requests an ASCII-capable layout without changing
        // the device's keyboard preferences. Verify actual secure-field input.
        try await wait("secure input keyboard", app) { app.keyboards.firstMatch.exists }
        try await wait("ASCII-capable API-key keyboard", app) { app.keyboards.keys["q"].exists }
        field.typeText(value)
        try await wait("complete secure input", app) { (field.value as? String)?.count == value.count }
    }
    private func replace(_ field: XCUIElement, with value: String, _ app: XCUIApplication) async throws {
        try await reveal(field, app)
        try await tap(field, "edit text", app)
        // Focusing can lift the footer above this field. Re-reveal against its
        // new visible viewport before long-pressing or typing into the editor.
        try await reveal(field, app)
        let previous = field.value as? String ?? ""
        if !previous.isEmpty && previous != field.placeholderValue {
            field.press(forDuration: 1)
            try await wait("native selection menu", app) {
                (app.menuItems["Select All"].firstMatch.exists && app.menuItems["Select All"].firstMatch.isHittable) ||
                    (app.buttons["Select All"].firstMatch.exists && app.buttons["Select All"].firstMatch.isHittable)
            }
            let selectAll = app.menuItems["Select All"].firstMatch.isHittable ? app.menuItems["Select All"].firstMatch : app.buttons["Select All"].firstMatch
            try await tap(selectAll, "select existing text", app)
        }
        field.typeText(value)
        try await wait("exact edited text", app) { field.value as? String == value }
    }
    private func reveal(_ element: XCUIElement, _ app: XCUIApplication) async throws {
        for _ in 0..<8 {
            // Judge visibility only after the keyboard and footer settle: a secure
            // field's keyboard change moves both after the field is focused.
            try await settledKeyboardAndFooter(app)
            let keyboardTop = self.keyboardTop(app)
            let save = app.buttons["Save"].firstMatch
            let bottom = save.exists && save.isHittable ? min(keyboardTop, save.frame.minY) - 12 : keyboardTop - 86
            if element.exists && element.isHittable && element.frame.maxY <= bottom && app.frame.contains(element.frame) { return }
            let top = app.navigationBars.allElementsBoundByIndex.filter(\.isHittable).map(\.frame.maxY).max() ?? 100
            let above = element.exists && !element.frame.isEmpty && element.frame.minY < top
            let startY = above ? top + 25 : bottom - 20
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: startY)).press(forDuration: 0.1,
                thenDragTo: origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: startY + (above ? 180 : -180))),
                withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        try await wait("visible control", app) { element.isHittable }
    }
    /// The top of the whole input view. Its assistant bar (Passwords, predictions)
    /// sits above the key layout and covers fields just as the keys do.
    private func keyboardTop(_ app: XCUIApplication) -> CGFloat {
        let keyboard = app.keyboards.firstMatch
        guard keyboard.exists, !keyboard.frame.isEmpty else { return app.frame.maxY }
        let input = app.otherElements["inputView"].firstMatch
        return input.exists && !input.frame.isEmpty ? min(input.frame.minY, keyboard.frame.minY) : keyboard.frame.minY
    }
    private func settledKeyboardAndFooter(_ app: XCUIApplication) async throws {
        var last: [CGFloat]?
        var stableSince: Date?
        try await wait("settled keyboard and footer", app) {
            let save = app.buttons["Save"].firstMatch
            let current = [keyboardTop(app), save.exists ? save.frame.minY : -1]
            if current != last { last = current; stableSince = Date(); return false }
            guard let stableSince else { stableSince = Date(); return false }
            return Date().timeIntervalSince(stableSince) >= 0.4
        }
    }
    private func toggleAuthentication(_ app: XCUIApplication) async throws {
        let control = app.switches["Sign in with an API key"]
        try await reveal(control, app)
        let previous = control.value as? String
        // SwiftUI exposes both the row and its trailing native switch. The
        // row's center is a label and is not a toggle target on iOS 18.
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        try await wait("authentication toggle changes", app) { control.value as? String != previous }
    }
    private func tap(_ element: XCUIElement, _ name: String, _ app: XCUIApplication) async throws {
        try await stable(element, name, app)
        element.tap()
    }
    private func stable(_ element: XCUIElement, _ name: String, _ app: XCUIApplication) async throws {
        var lastFrame: CGRect?
        var stableSince: Date?
        try await wait(name, app) {
            guard element.exists && element.isEnabled && element.isHittable else {
                stableSince = nil; return false
            }
            let frame = element.frame
            if frame != lastFrame { lastFrame = frame; stableSince = Date(); return false }
            guard let stableSince else { stableSince = Date(); return false }
            return Date().timeIntervalSince(stableSince) >= 0.4
        }
    }
    private func wait(_ name: String, _ app: XCUIApplication, condition: () -> Bool) async throws {
        let until = Date().addingTimeInterval(20)
        while Date() < until {
            dismissSyntheticPasswordPrompt(app)
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        attach(app, "failure-" + name)
        XCTFail("Timed out waiting for " + name); throw Failure.timeout
    }
    private func dismissSyntheticPasswordPrompt(_ app: XCUIApplication) {
        // iOS may offer Passwords after a SecureField is submitted. Keep the
        // synthetic fixture key out of that system store and continue the UI flow.
        for prompt in [app.sheets["Save Password?"], app.alerts["Save Password?"]] {
            guard prompt.exists else { continue }
            let decline = prompt.buttons["Not Now"]
            if decline.exists && decline.isHittable { decline.tap() }
        }
    }
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
        let tree = XCTAttachment(string: app.debugDescription); tree.name = name + "-tree"; tree.lifetime = .keepAlways; add(tree)
    }
    private enum Failure: Error { case timeout }
}
#endif
