#if DEBUG
import XCTest

@MainActor final class SettingsUITests: XCTestCase {
    func testCacheClearShowsMeasuredSizeAndCanRefill() async throws {
        continueAfterFailure = false
        let app = try await launch()
        defer { attach(app, "cache-refilled"); app.terminate() }
        let post = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post 1[,\u{00a0}\u{202f} ]?000")).firstMatch
        try await wait("cached Browse images", app: app) { post.isHittable }
        try await settings(app)
        let clear = app.buttons["Clear image cache"].firstMatch
        try await reveal(clear, app)
        let size = app.descendants(matching: .any).matching(identifier: "settings.cache.disk").firstMatch
        let zero = ByteCountFormatter.string(fromByteCount: 0, countStyle: .file)
        func sizeText() -> String {
            guard size.exists else { return "" }
            return ([size.label, size.value as? String ?? ""] + size.staticTexts.allElementsBoundByIndex.map(\.label)).joined(separator: " ")
        }
        try await wait("measured nonempty image cache", app: app) {
            clear.isEnabled && sizeText().contains("B") && !sizeText().contains(zero)
        }
        attach(app, "cache-before-clear")
        try await tap(clear, "clear cache", app)
        try await wait("measured empty cache", app: app) { clear.isEnabled && sizeText().contains(zero) }
        attach(app, "cache-after-clear")
        app.navigationBars["Settings"].buttons.element(boundBy: 0).tap()
        try await tap(app.buttons["Done"].firstMatch, "close Accounts", app)
        try await tap(post, "load original after clearing", app)
        let back = app.navigationBars.firstMatch.buttons.element(boundBy: 0)
        try await tap(back, "Back after refill", app)
        try await settings(app)
        try await reveal(clear, app)
        try await wait("same cache can refill", app: app) {
            clear.isEnabled && sizeText().contains("B") && !sizeText().contains(zero)
        }
    }

    func testSearchUsesNativePlacementWithoutAnObsoleteBottomPreference() async throws {
        continueAfterFailure = false
        let app = try await launch()
        defer { attach(app, "native-search-settings"); app.terminate() }
        if #available(iOS 26.0, *) {
            let button = app.searchFields.firstMatch
            try await wait("Browse top search", app: app) { button.isHittable }
            XCTAssertLessThan(button.frame.maxY, app.frame.midY)
            XCTAssertFalse(app.tabBars.buttons["Search"].exists)
        } else {
            try await wait("legacy searchable", app: app) { app.searchFields.firstMatch.isHittable }
        }
        try await settings(app)
        XCTAssertFalse(app.switches["Search beside the tab bar"].exists)
    }

    func testLayoutPreferenceUpdatesExistingBrowseAndRemainsSelected() async throws {
        continueAfterFailure = false
        let app = try await launch()
        defer { attach(app, "layout-final"); app.terminate() }
        let post = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post 1[,\u{00a0}\u{202f} ]?000")).firstMatch
        try await wait("initial grid", app: app) { post.isHittable }
        let gridWidth = post.frame.width
        try await settings(app)
        let layout = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Layout,")).firstMatch
        try await tap(layout, "layout picker", app)
        try await tap(app.buttons["Comic reader"].firstMatch, "comic layout", app)
        try await wait("selected Comic preference", app: app) { layout.value as? String == "Comic reader" || layout.label.contains("Comic reader") }
        app.navigationBars["Settings"].buttons.element(boundBy: 0).tap()
        try await tap(app.buttons["Done"].firstMatch, "close Accounts", app)
        try await wait("existing Browse receives preference", app: app) { post.isHittable && post.frame.width > gridWidth * 1.4 }
        attach(app, "browse-after-layout-change")
        try await settings(app)
        try await wait("Comic preference after reopening Settings", app: app) { layout.value as? String == "Comic reader" || layout.label.contains("Comic reader") }
    }

    func testSavedLogSelectionRequiresConfirmationAndDeletesOnlyAfterConfirming() async throws {
        continueAfterFailure = false
        let app = try await launch()
        defer { attach(app, "diagnostics-final"); app.terminate() }
        try await settings(app)
        let diagnostics = app.buttons["Diagnostics"].firstMatch
        try await reveal(diagnostics, app)
        try await tap(diagnostics, "diagnostics", app)
        try await wait("live diagnostics", app: app) { app.navigationBars["Live logs"].exists }
        try await tap(app.buttons["Log actions"].firstMatch, "log actions", app)
        try await tap(app.buttons["Saved logs"].firstMatch, "saved log files", app)
        let filesBar = app.navigationBars["Saved logs"]
        try await tap(filesBar.buttons["Edit"], "edit saved files", app)
        try await tap(filesBar.buttons["Select all"], "select saved files", app)
        let delete = app.buttons["Delete selected logs"].firstMatch
        try await tap(delete, "request selected delete", app)
        try await wait("delete confirmation", app: app) { app.buttons["Delete"].isHittable }
        attach(app, "selected-log-delete-confirmation")
        if app.buttons["Cancel"].firstMatch.exists {
            try await tap(app.buttons["Cancel"].firstMatch, "cancel deletion", app)
        } else {
            // iOS 26 presents this native confirmation as a popover. Its
            // accessible outside-dismiss region replaces a visible Cancel row.
            try await tap(app.otherElements["PopoverDismissRegion"], "dismiss confirmation", app)
        }
        XCTAssertTrue(delete.isEnabled)
        try await tap(delete, "request selected delete again", app)
        try await tap(app.buttons["Delete"].firstMatch, "confirm selected delete", app)
        try await wait("selection cleared after deletion", app: app) { !delete.isEnabled && app.staticTexts["0 selected"].exists }
        attach(app, "saved-logs-after-delete")
    }

    private func launch() async throws -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", UUID().uuidString,
                               "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCUIDevice.shared.orientation = .portrait
        try await wait("portrait settings viewport", app: app) { app.frame.height > app.frame.width }
        return app
    }
    private func settings(_ app: XCUIApplication) async throws {
        try await tap(app.buttons["Accounts"].firstMatch, "Accounts", app)
        try await reveal(app.buttons["Settings"].firstMatch, app)
        try await tap(app.buttons["Settings"].firstMatch, "Settings", app)
    }
    private func reveal(_ element: XCUIElement, _ app: XCUIApplication) async throws {
        for _ in 0..<8 {
            if element.isHittable && app.frame.contains(element.frame) { return }
            app.swipeUp(velocity: .slow)
        }
        try await wait("visible settings row", app: app) { element.isHittable }
    }
    private func tap(_ element: XCUIElement, _ name: String, _ app: XCUIApplication) async throws {
        try await wait(name, app: app) { element.exists && element.isEnabled && element.isHittable }
        element.tap()
    }
    private func wait(_ name: String, app: XCUIApplication, condition: () -> Bool) async throws {
        let until = Date().addingTimeInterval(15)
        while Date() < until {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        attach(app, "failure-" + name)
        let tree = XCTAttachment(string: app.debugDescription); tree.name = name; tree.lifetime = .keepAlways; add(tree)
        XCTFail("Timed out waiting for " + name); throw Failure.timeout
    }
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
    private enum Failure: Error { case timeout }
}
#endif
