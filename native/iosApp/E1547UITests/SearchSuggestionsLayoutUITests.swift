#if DEBUG
import XCTest

@MainActor final class SearchSuggestionsLayoutUITests: XCTestCase {
    func testNativeSuggestionsFollowTheTopField() async throws {
        try await verifySuggestions(theme: "light")
    }
    func testNativeSuggestionsInDarkAppearance() async throws {
        try await verifySuggestions(theme: "dark")
    }
    private func verifySuggestions(theme: String) async throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", UUID().uuidString,
                               "--e1547-ui-queue", "-appearance.theme", theme,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        try await wait(app, "portrait Browse") { app.frame.height > app.frame.width }
        let field = app.searchFields.firstMatch
        try await wait(app, "native field") { field.isHittable }
        field.tap(); field.typeText("tag_37")
        let single = app.buttons["search.suggestion.tag_37"]
        try await wait(app, "native suggestions") { single.isHittable }
        XCTAssertGreaterThanOrEqual(single.frame.minY, field.frame.maxY)
        attach(app, theme + "-native-suggestion-below-top-field")
        single.tap()
        try await wait(app, "completion preserves editing") { field.value as? String == "tag_37 " && app.keyboards.firstMatch.isHittable }
        let cancel = app.buttons["Close"].firstMatch.exists ? app.buttons["Close"].firstMatch : app.buttons["Cancel"].firstMatch
        cancel.tap()
        try await wait(app, "Browse restored") { app.buttons["browse.feed.home"].isHittable }
    }
    func testLegacyLibrarySearchRevealsByPullingTheList() async throws {
        guard #unavailable(iOS 26.0) else { throw XCTSkip("Legacy search drawer") }
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", UUID().uuidString,
                               "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        try await wait(app, "portrait Library journey") { app.frame.height > app.frame.width }
        try await wait(app, "Library tab") { app.tabBars.buttons["Library"].isHittable }
        app.tabBars.buttons["Library"].tap()
        try await wait(app, "Library list") { app.buttons["Pools"].firstMatch.isHittable }
        let field = app.searchFields["Search library"]
        try await stable(app, "initial collapsed search") { !field.isHittable }
        attach(app, "library-initial-search-drawer")
        app.collectionViews.firstMatch.swipeDown(velocity: .slow)
        try await wait(app, "search revealed by pull") { field.isHittable }
        attach(app, "library-search-revealed")
        app.collectionViews.firstMatch.swipeUp(velocity: .slow)
        try await stable(app, "search hides with scrolling") { !field.isHittable }
        attach(app, "library-search-collapsed")
        app.buttons["Pools"].firstMatch.tap()
        try await wait(app, "Pools list") { app.navigationBars["Pools"].isHittable }
        try await stable(app, "Pools search also collapsed") { !app.searchFields["Search pools"].isHittable }
        let firstPool = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "fixture reading order")).firstMatch
        try await wait(app, "first pool below navigation") {
            firstPool.isHittable && firstPool.frame.minY >= app.navigationBars["Pools"].frame.maxY
        }
        app.collectionViews.firstMatch.swipeDown(velocity: .slow)
        try await wait(app, "Pools search revealed by pull") { app.searchFields["Search pools"].isHittable }
        attach(app, "pools-search-revealed")
        app.collectionViews.firstMatch.swipeUp(velocity: .slow)
        try await stable(app, "Pools search hides again") { !app.searchFields["Search pools"].isHittable }
        app.collectionViews.firstMatch.swipeDown(velocity: .slow)
        let poolSearch = app.searchFields["Search pools"]
        try await wait(app, "Pools search can reopen") { poolSearch.isHittable }
        poolSearch.tap()
        poolSearch.typeText("fixture*")
        app.keyboards.buttons["Search"].tap()
        try await wait(app, "Pools query filters results") {
            firstPool.isHittable && !app.staticTexts["user 25"].exists && poolSearch.value as? String == "fixture*"
        }
        app.buttons["Cancel"].firstMatch.tap()
        app.navigationBars["Pools"].buttons.element(boundBy: 0).tap()
        try await stable(app, "Library keeps its drawer state on return") {
            app.navigationBars["Library"].isHittable && !field.isHittable
        }
    }
    private func stable(_ app: XCUIApplication, _ name: String, condition: () -> Bool) async throws {
        var since: Date?
        try await wait(app, name) {
            guard condition() else { since = nil; return false }
            if since == nil { since = Date() }
            return Date().timeIntervalSince(since!) >= 0.5
        }
    }
    private func wait(_ app: XCUIApplication, _ name: String, condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(20)
        while Date() < end {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        attach(app, "failure-" + name)
        let tree = XCTAttachment(string: app.debugDescription); tree.lifetime = .keepAlways; add(tree)
        XCTFail("Timed out: " + name); throw Failure.timeout
    }
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
    private enum Failure: Error { case timeout }
}
#endif
