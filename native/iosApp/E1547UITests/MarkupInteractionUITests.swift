#if DEBUG
import XCTest

/// Exercises the production comment editor and its native Preview. No fixture
/// mutation or alternate product screen is needed to supply the document.
@MainActor final class MarkupInteractionUITests: XCTestCase {
    func testCommentPreviewOpensRevealedSpoilerLinkAndImplicitTopReturnsToBeginning() async throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", UUID().uuidString,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer {
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "markup-preview-final"; screenshot.lifetime = .keepAlways; add(screenshot)
            app.terminate()
        }
        try await tap(app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post 1[,\u{00a0}\u{202f} ]?000")).firstMatch, in: app)
        let comments = app.buttons["Comments"].firstMatch
        for _ in 0..<14 where !comments.isHittable { app.swipeUp() }
        try await tap(comments, in: app)
        try await tap(app.buttons["Write comment"].firstMatch, in: app)
        let editor = app.textViews["Message text"].firstMatch
        try await tap(editor, in: app)
        let body = "Document start\n\nInline: [spoiler]\"Open fixture profile\":[/users/42] tail[/spoiler]\n\n"
            + (1...24).map { "Paragraph \($0) keeps this preview taller than its viewport." }.joined(separator: "\n\n")
            + "\n\n\"Back to top\":#top"
        editor.typeText(body)
        XCTAssertEqual(editor.value as? String, body)
        try await tap(app.segmentedControls.buttons["Preview"].firstMatch, in: app)
        // iOS18 exposes each attributed paragraph as one StaticText, not
        // separate Link nodes. These short lines keep each target on one row.
        let hidden = "Inline: Show spoiler", revealed = "Inline: Open fixture profile tail"
        try await tapText(hidden, at: 0.8, in: app)
        try await tapText(revealed, at: 0.96, in: app) // Ordinary spoiler text still toggles.
        try await tapText(hidden, at: 0.8, in: app)
        try await tapText(revealed, at: 0.5, in: app) // The nested profile link keeps its own action.
        try await wait(in: app) { app.navigationBars["reader"].isHittable }
        try await tap(app.navigationBars["reader"].buttons.element(boundBy: 0), in: app)
        try await wait(in: app) { app.navigationBars["Write comment"].isHittable }

        let beginning = app.staticTexts["Document start"].firstMatch
        // The actual snapshot shows Preview expanded within a scrolling Form:
        // its inner ScrollView has one page, while this CollectionView has three.
        let form = app.collectionViews.containing(.staticText, identifier: "Document start").firstMatch
        // A container's center is occupied by its child ScrollView, so XCTest
        // can report the Form itself non-hittable even while its rows are visible.
        try await wait("preview after profile return", in: app) { beginning.isHittable && form.exists && !form.frame.isEmpty }
        let originalY = beginning.frame.minY
        let top = app.staticTexts["Back to top"].firstMatch
        for _ in 0..<12 where !visible(top, in: app) { scrollForm(form, in: app) }
        try await wait("implicit top target after scrolling", in: app) { visible(top, in: app) && !visible(beginning, in: app) }
        try await tap(top, in: app)
        try await wait("implicit top returns to the original position", in: app) { visible(beginning, in: app) && abs(beginning.frame.minY - originalY) < 3 }
        XCTAssertTrue(app.navigationBars["Write comment"].isHittable, "An implicit anchor must remain inside the editor")
    }

    private func tapText(_ label: String, at x: CGFloat, in app: XCUIApplication) async throws {
        let text = app.staticTexts[label].firstMatch
        try await wait("markup paragraph: " + label, in: app) { text.exists && text.isHittable }
        text.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
    }
    private func viewport(in app: XCUIApplication) -> CGRect {
        let top = app.navigationBars["Write comment"].frame.maxY + 8
        let bottom = app.buttons["Send"].firstMatch.frame.minY - 8
        return CGRect(x: app.frame.minX, y: top, width: app.frame.width, height: max(0, bottom - top))
    }
    private func visible(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        element.exists && element.isHittable && viewport(in: app).contains(element.frame)
    }
    private func scrollForm(_ form: XCUIElement, in app: XCUIApplication) {
        let visible = viewport(in: app)
        // The observed Form margin is outside the nested Preview's hit area.
        let x = form.frame.minX + 8
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: x, dy: visible.maxY - 12))
        let end = origin.withOffset(CGVector(dx: x, dy: max(visible.minY + 12, visible.maxY - 312)))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
    }
    private func tap(_ element: XCUIElement, in app: XCUIApplication) async throws {
        try await wait(in: app) { element.exists && element.isHittable && element.isEnabled }
        element.tap()
    }
    private func wait(_ name: String = "native markup interaction", in app: XCUIApplication, condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while ContinuousClock.now < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "markup-preview-timeout-" + name; tree.lifetime = .keepAlways; add(tree)
        XCTFail("Timed out waiting for " + name)
        throw WaitError.timeout
    }
    private enum WaitError: Error { case timeout }
}
#endif
