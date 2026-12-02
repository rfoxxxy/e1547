#if DEBUG
import XCTest

@MainActor final class ContextSearchUITests: XCTestCase {
    func testPoolsFilterCancelAndSwipeDiscardDraftBeforeOrdinarySearch() async throws {
        let app = launch()
        defer { attach(app, "pools-filter-draft-final"); app.terminate() }
        try await openCollection("Pools", app)
        try await openFilters("Pools", app)
        try await choose("Category", "Series", app)
        try await choose("Sort by", "Created", app)
        try await replace(app.textFields["Name"], with: "*", app)
        try await submitFilters(app)
        let result = row("user 25", app)
        try await wait(app, "committed pool results") { result.isHittable }
        var committedName = "*"

        for (interactive, nextQuery) in [(false, "user_*"), (true, "user_2*")] {
            let before = result.frame
            try await openFilters("Pools", app)
            try await choose("Category", "Collection", app)
            try await choose("Sort by", "Updated", app)
            try await replace(app.textFields["Name"], with: "discarded_pool", app)
            try await dismissFilters(interactively: interactive, app)
            try await wait(app, "same pool results after dismissal") { result.isHittable }
            XCTAssertEqual(result.frame.minY, before.minY, accuracy: 2)
            try await openFilters("Pools", app)
            XCTAssertEqual(app.textFields["Name"].value as? String, committedName)
            assertSelection("Category", "Series", app)
            assertSelection("Sort by", "Created", app)
            try await dismissFilters(interactively: false, app)
            try await submitSearch("Search pools", nextQuery, app)
            try await wait(app, "ordinary pool search retains committed category") {
                result.isHittable && !row("fixture reading order", app).exists
            }
            committedName = nextQuery
        }
    }

    func testForumFilterCancelAndSwipeDiscardDraftBeforeOrdinarySearch() async throws {
        let app = launch()
        defer { attach(app, "forum-filter-draft-final"); app.terminate() }
        try await openCollection("Forum", app)
        try await openFilters("Forum", app)
        try await choose("Sort by", "Oldest first", app)
        try await choose("Sticky", "No", app)
        try await choose("Locked", "No", app)
        try await replace(app.textFields["Search topics"], with: "Title", app)
        try await submitFilters(app)
        let result = row("Title 3", app)
        try await wait(app, "committed forum results") { result.isHittable && !row("Title 1", app).exists }
        var committedTitle = "Title"

        for (interactive, nextQuery) in [(false, "Title 3"), (true, "*3")] {
            let before = result.frame
            try await openFilters("Forum", app)
            try await choose("Category", "General", app)
            try await choose("Sort by", "Newest first", app)
            try await choose("Sticky", "Yes", app)
            try await choose("Locked", "Yes", app)
            try await replace(app.textFields["Search topics"], with: "discarded_topic", app)
            try await dismissFilters(interactively: interactive, app)
            try await wait(app, "same forum results after dismissal") { result.isHittable }
            XCTAssertEqual(result.frame.minY, before.minY, accuracy: 2)
            try await openFilters("Forum", app)
            XCTAssertEqual(app.textFields["Search topics"].value as? String, committedTitle)
            assertSelection("Category", "All", app)
            assertSelection("Sort by", "Oldest first", app)
            assertSelection("Sticky", "No", app)
            assertSelection("Locked", "No", app)
            try await dismissFilters(interactively: false, app)
            try await submitSearch("Search topics", nextQuery, app)
            try await wait(app, "ordinary forum search retains committed filters") { result.isHittable }
            committedTitle = nextQuery
        }
    }

    func testLibrarySearchFiltersAndNavigatesInItsExistingStack() async throws {
        let app = launch()
        defer { attach(app, "native-library-search"); app.terminate() }
        try await wait(app, "Library") { app.tabBars.buttons["Library"].isHittable }
        app.tabBars.buttons["Library"].tap()
        try await wait(app, "Library rows") { app.buttons["Pools"].firstMatch.isHittable }
        let field = app.searchFields["Search library"]
        if !field.isHittable { app.collectionViews.firstMatch.swipeDown(velocity: .slow) }
        try await wait(app, "native Library search") { field.isHittable }
        field.tap(); field.typeText("Pools")
        try await wait(app, "filtered Library") { app.buttons["Pools"].firstMatch.isHittable && !app.buttons["Forum"].firstMatch.exists }
        XCTAssertTrue(app.navigationBars["Library"].exists)
        XCTAssertFalse(app.navigationBars["Search"].exists)
        app.buttons["Pools"].firstMatch.tap()
        try await wait(app, "Pools in same stack") { app.navigationBars["Pools"].isHittable }
        app.navigationBars["Pools"].buttons.element(boundBy: 0).tap()
        try await wait(app, "original Library restored") { app.buttons["Forum"].firstMatch.isHittable }
    }

    func testHomeAndHotRemainInBrowseWithAccountAccess() async throws {
        let app = launch()
        defer { attach(app, "home-hot-final"); app.terminate() }
        let home = app.buttons["browse.feed.home"]
        try await wait(app, "Home and Hot") { home.isHittable }
        for name in ["Hot", "Home", "Hot"] {
            let feed = app.buttons[name == "Home" ? "browse.feed.home" : "browse.feed.hot"]
            feed.tap()
            try await wait(app, name + " selected") { feed.isSelected && home.isHittable }
            let bar = app.navigationBars.firstMatch
            XCTAssertGreaterThanOrEqual(feed.frame.minY, bar.frame.minY - 0.01)
            XCTAssertLessThanOrEqual(feed.frame.maxY, bar.frame.maxY)
            XCTAssertGreaterThanOrEqual(feed.frame.minX, 0)
            XCTAssertLessThanOrEqual(feed.frame.maxX, app.frame.maxX)
            XCTAssertGreaterThanOrEqual(feed.frame.height, 44 - 0.01)
            XCTAssertTrue(app.buttons["Accounts"].firstMatch.isHittable)
            XCTAssertFalse(app.navigationBars["Hot"].exists)
            try await wait(app, "top search in " + name) { app.searchFields.firstMatch.isHittable }
            attach(app, "browse-" + name)
        }
        let post = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post 1[,\u{00a0}\u{202f} ]?000")).firstMatch
        try await wait(app, "Hot post") { post.isHittable }
        post.press(forDuration: 1)
        app.buttons["Select"].firstMatch.tap()
        try await wait(app, "selection replaces feed controls") {
            !home.isHittable && app.navigationBars.firstMatch.buttons["Cancel"].isHittable
        }
        app.navigationBars.firstMatch.buttons["Cancel"].tap()
        try await wait(app, "feed controls return after selection") { home.isHittable }
        app.buttons["Accounts"].firstMatch.tap()
        try await wait(app, "Accounts sheet from Hot") { app.navigationBars["Accounts"].isHittable }
    }
    private func openCollection(_ name: String, _ app: XCUIApplication) async throws {
        try await tap(app.tabBars.buttons["Library"], "Library", app)
        try await tap(app.buttons[name].firstMatch, name, app)
        try await wait(app, name + " collection") { app.navigationBars[name].isHittable }
    }
    private func openFilters(_ collection: String, _ app: XCUIApplication) async throws {
        if collection == "Forum" {
            let options = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Forum options")).firstMatch
            try await tap(options, "Forum options", app)
        }
        try await tap(app.buttons["Search options"].firstMatch, "open filters", app)
        try await wait(app, "filter sheet") { app.navigationBars["Search options"].isHittable }
    }
    private func choose(_ label: String, _ value: String, _ app: XCUIApplication) async throws {
        try await tap(picker(label, app), label + " picker", app)
        try await tap(app.buttons[value].firstMatch, value + " option", app)
        assertSelection(label, value, app)
    }
    private func assertSelection(_ label: String, _ value: String, _ app: XCUIApplication,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let control = picker(label, app)
        XCTAssertTrue(control.value as? String == value || control.label == label + ", " + value,
                      "Expected \(label) = \(value), got \(control.label), \(String(describing: control.value))",
                      file: file, line: line)
    }
    private func picker(_ label: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, label + ", ")).firstMatch
    }
    private func submitFilters(_ app: XCUIApplication) async throws {
        let button = app.buttons["Search"].firstMatch
        try await wait(app, "filter submit above keyboard") {
            button.isHittable && (!app.keyboards.firstMatch.isHittable || button.frame.maxY <= app.keyboards.firstMatch.frame.minY)
        }
        button.tap()
        try await wait(app, "filter search submitted") { !app.navigationBars["Search options"].exists }
    }
    private func dismissFilters(interactively: Bool, _ app: XCUIApplication) async throws {
        let bar = app.navigationBars["Search options"]
        if interactively {
            let start = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        } else {
            try await tap(bar.buttons["Cancel"], "cancel filters", app)
        }
        try await wait(app, "filter sheet dismissed") { !bar.exists }
    }
    private func submitSearch(_ prompt: String, _ query: String, _ app: XCUIApplication) async throws {
        let field = app.searchFields[prompt]
        if !field.isHittable { app.collectionViews.firstMatch.swipeDown(velocity: .slow) }
        try await replace(field, with: query, app)
        try await tap(app.keyboards.buttons["Search"], "submit collection search", app)
        try await wait(app, "collection search submitted") { !app.keyboards.firstMatch.exists }
        let close = app.navigationBars.buttons.matching(NSPredicate(format: "label == 'Close' OR label == 'Cancel'")).firstMatch
        if close.exists {
            try await tap(close, "close committed collection search", app)
            try await wait(app, "collection toolbar restored") { !close.exists }
        }
    }
    private func replace(_ field: XCUIElement, with value: String, _ app: XCUIApplication) async throws {
        try await tap(field, "edit field", app)
        let old = field.value as? String ?? ""
        let count = old == field.placeholderValue ? 0 : old.count
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count) + value)
    }
    private func row(_ title: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }
    private func tap(_ element: XCUIElement, _ name: String, _ app: XCUIApplication) async throws {
        try await wait(app, name) { element.exists && element.isEnabled && !element.frame.isEmpty && app.frame.contains(element.frame) }
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", UUID().uuidString,
                               "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch(); return app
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
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
    }
    private enum Failure: Error { case timeout }
}
#endif
