#if DEBUG
import XCTest

@MainActor final class PhotosQueueUITests: XCTestCase {
    /// Saves one generated local JPEG through the actual add-only PhotoKit path.
    /// It never requests permission to read the photo library or deletes assets.
    func testOriginalJPEGCompletesOnlyAfterTheSystemPhotoSave() async throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", UUID().uuidString,
                               "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { capture(app, "final-photo-queue"); app.terminate() }
        let tile = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post 1[,\u{00a0}\u{202f} ]?000")).firstMatch
        try await wait("fixture JPEG", app: app) { tile.exists && tile.isHittable }
        tile.tap()
        let save = app.buttons["Save original to Photos"].firstMatch
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<12 {
            let top = app.navigationBars.firstMatch.frame.maxY + 12
            let bottom = app.tabBars.firstMatch.frame.minY - 12
            if save.exists && save.frame.minY >= top && save.frame.maxY <= bottom { break }
            let upwards = !save.exists || save.frame.maxY > bottom
            let startY = upwards ? bottom - 20 : top + 20
            let endY = startY + (upwards ? -150.0 : 150.0)
            origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: startY))
                .press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: endY)),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        try await wait("native Save original to Photos", app: app) {
            save.exists && save.isEnabled && save.frame.minY >= app.navigationBars.firstMatch.frame.maxY &&
                save.frame.maxY < app.tabBars.firstMatch.frame.minY
        }
        save.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let until = Date().addingTimeInterval(5)
        while Date() < until {
            let alert = system.alerts.firstMatch
            if alert.exists {
                let text = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
                XCTAssertTrue(text.localizedCaseInsensitiveContains("photo"), "Only the expected Photos permission may be accepted")
                let buttons = alert.buttons.allElementsBoundByIndex.filter {
                    $0.label.localizedCaseInsensitiveContains("allow") && !$0.label.localizedCaseInsensitiveContains("don't") &&
                    !$0.label.localizedCaseInsensitiveContains("don’t") && !$0.label.localizedCaseInsensitiveContains("not")
                }
                XCTAssertEqual(buttons.count, 1, "The add-only prompt must offer one explicit allow action")
                try XCTUnwrap(buttons.first).tap()
                break
            }
            if app.buttons["Tasks"].exists { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        try await wait("accepted photo job", app: app) { app.buttons["Tasks"].exists }
        app.tabBars.buttons["Library"].tap()
        let tasks = app.buttons["Tasks"].firstMatch
        try await wait("Tasks route", app: app) { tasks.exists && tasks.isHittable }
        tasks.tap()
        try await wait("actual PhotoKit completion", app: app) {
            app.staticTexts["Completed"].exists && app.staticTexts["Save original to Photos"].exists
        }
        capture(app, "original-JPEG-PhotoKit-completed")
    }
    private func wait(_ name: String, app: XCUIApplication, condition: () -> Bool) async throws {
        let until = Date().addingTimeInterval(20)
        while Date() < until {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        capture(app, "failure-" + name)
        let tree = XCTAttachment(string: app.debugDescription); tree.name = name; tree.lifetime = .keepAlways; add(tree)
        XCTFail("Timed out waiting for " + name); throw Failure.timeout
    }
    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
    }
    private enum Failure: Error { case timeout }
}
#endif
