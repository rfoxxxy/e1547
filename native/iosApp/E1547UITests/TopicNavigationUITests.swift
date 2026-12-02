#if DEBUG
import XCTest

@MainActor final class TopicNavigationUITests: XCTestCase {
    func testAuthorBackKeepsLaterReplyPagesAndScrolledPosition() async throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", UUID().uuidString,
                               "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        defer { attach(app, "topic-return-final"); app.terminate() }
        XCUIDevice.shared.orientation = .portrait
        try await wait("portrait topic viewport", app) { app.frame.height > app.frame.width }

        // The workflow corpus has three replies. A native page-size override
        // puts the owned reply on page three after changing the sort order.
        // Large Dynamic Type makes those existing rows exceed the viewport.
        try await setOneReplyPerPage(app)
        try await tap(app.tabBars.buttons["Library"], "Library", app)
        let forum = app.buttons["Forum"].firstMatch
        try await reveal(forum, "Forum", app)
        try await tap(forum, "Forum", app)
        let topic = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Title 1")).firstMatch
        try await tap(topic, "fixture topic 1140", app)
        let topicBar = app.navigationBars["Title 1"]
        try await wait("oldest reply first", app) {
            topicBar.isHittable && visibleReplies(app).first == 1224
        }
        let options = app.descendants(matching: .any).matching(identifier: "topic.options").firstMatch
        // The visible native Menu has a non-hittable AX wrapper on iOS 18.
        // Require its actual toolbar frame, then verify the menu really opens.
        try await wait("topic options frame", app) {
            options.exists && !options.frame.isEmpty && topicBar.frame.contains(options.frame)
        }
        options.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let oldest = app.buttons["Oldest first"].firstMatch
        try await wait("topic sort menu opened", app) { oldest.exists && oldest.isHittable && oldest.isEnabled }
        try await tap(oldest, "change to newest first", app)
        try await wait("sort resets to newest reply", app) { visibleReplies(app).first == 1245 }

        let author = app.buttons["reader"].firstMatch
        try await reveal(author, "reader on the third reply page", app)
        for _ in 0..<8 where visibleReplies(app).contains(1245) {
            scroll(app, by: 100)
        }
        let selected = reply(1224, app)
        try await wait("third-page reply and author", app) {
            selected.exists && author.isHittable && viewport(app).contains(author.frame)
        }
        XCTAssertFalse(visibleReplies(app).contains(1245), "The first page must be scrolled out of view")
        let before = selected.frame
        let visibleBefore = visibleReplies(app)
        XCTAssertTrue(visibleBefore.contains(1224))
        attach(app, "topic-third-page-before-author")

        try await tap(author, "reply author profile", app)
        let profileBar = app.navigationBars["reader"]
        try await wait("reader profile", app) { profileBar.isHittable && !topicBar.isHittable }
        try await tap(profileBar.buttons.element(boundBy: 0), "Back to topic", app)
        try await wait("retained third-page reply", app) {
            topicBar.isHittable && !profileBar.exists && author.isHittable && selected.exists
        }
        // Keep observing through the restarted .task and its asynchronous
        // response; checking only the first pop frame misses the old reset.
        for _ in 0..<10 {
            XCTAssertEqual(visibleReplies(app), visibleBefore)
            XCTAssertEqual(selected.frame.minY, before.minY, accuracy: 2)
            XCTAssertEqual(selected.frame.height, before.height, accuracy: 2)
            try await Task.sleep(for: .milliseconds(100))
        }
        attach(app, "topic-third-page-after-back")
    }

    private func setOneReplyPerPage(_ app: XCUIApplication) async throws {
        try await tap(app.buttons["Accounts"].firstMatch, "Accounts", app)
        let settings = app.buttons["Settings"].firstMatch
        try await reveal(settings, "Settings", app)
        try await tap(settings, "Settings", app)
        let preferences = app.buttons["Account Preferences"].firstMatch
        try await reveal(preferences, "Account Preferences", app)
        try await tap(preferences, "Account Preferences", app)
        let useServer = app.switches["Use Account Page Size"].firstMatch
        try await reveal(useServer, "account page size toggle", app)
        // SwiftUI exposes the label and switch as one wide AX row. Hit the
        // native switch at its trailing edge, not the multiline label.
        useServer.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        try await wait("local page size enabled", app) { useServer.value as? String == "0" }
        let size = app.textFields["Posts per Page"].firstMatch
        try await reveal(size, "page size field", app)
        try await tap(size, "page size field", app)
        let current = try XCTUnwrap(size.value as? String)
        size.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + "1")
        XCTAssertEqual(size.value as? String, "1")
        try await tap(app.buttons["Save"].firstMatch, "save local page size", app)
        try await tap(app.navigationBars["Settings"].buttons.element(boundBy: 0), "Back to Accounts", app)
        try await tap(app.buttons["Done"].firstMatch, "close Accounts", app)
    }

    private func reply(_ id: Int, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "topic.reply.\(id)").firstMatch
    }
    private func visibleReplies(_ app: XCUIApplication) -> [Int] {
        let visible = viewport(app)
        return [1224, 1231, 1245].filter {
            let row = reply($0, app)
            return row.exists && row.frame.intersection(visible).height > 1
        }.sorted { reply($0, app).frame.minY < reply($1, app).frame.minY }
    }
    private func viewport(_ app: XCUIApplication) -> CGRect {
        let top = app.navigationBars.allElementsBoundByIndex.filter(\.isHittable).map(\.frame.maxY).max() ?? app.frame.minY
        var bottom = app.tabBars.firstMatch.isHittable ? app.tabBars.firstMatch.frame.minY : app.frame.maxY - 40
        // A partially visible text field can report isHittable while its
        // center is covered by the large Dynamic Type Save footer.
        for overlay in [app.buttons["Save"].firstMatch, app.keyboards.firstMatch] where overlay.exists && overlay.isHittable {
            bottom = min(bottom, overlay.frame.minY)
        }
        return CGRect(x: app.frame.minX, y: top, width: app.frame.width, height: max(0, bottom - top))
    }
    private func reveal(_ element: XCUIElement, _ name: String, _ app: XCUIApplication) async throws {
        for _ in 0..<24 {
            let visible = viewport(app).insetBy(dx: 0, dy: 12)
            if element.exists && element.isHittable && visible.contains(element.frame) { return }
            let above = element.exists && !element.frame.isEmpty && element.frame.minY < visible.minY
            scroll(app, by: above ? -180 : 180)
        }
        try await wait(name, app) { element.exists && element.isHittable && viewport(app).contains(element.frame) }
    }
    private func scroll(_ app: XCUIApplication, by distance: CGFloat) {
        let visible = viewport(app).insetBy(dx: 0, dy: 24)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let startY = distance > 0 ? visible.maxY : visible.minY
        let start = origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: startY))
        let end = origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: startY - distance))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
    }
    private func tap(_ element: XCUIElement, _ name: String, _ app: XCUIApplication) async throws {
        try await wait(name, app) { element.exists && element.isEnabled && element.isHittable }
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }
    private func wait(_ name: String, _ app: XCUIApplication, condition: () -> Bool) async throws {
        let until = Date().addingTimeInterval(20)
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
