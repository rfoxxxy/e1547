#if DEBUG
import XCTest

@MainActor final class PrivacyUITests: XCTestCase {
    func testPINBlocksStartupAndCoversPresentedEditorAfterBackgrounding() async throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", UUID().uuidString,
                               "--e1547-ui-lock", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { attach(app, "privacy-final"); app.terminate() }
        XCUIDevice.shared.orientation = .portrait
        try await wait("portrait privacy viewport", app: app) { app.frame.height > app.frame.width }
        let pin = app.secureTextFields["lock.pin"]
        try await wait("startup PIN gate", app: app) { pin.exists && pin.isHittable }
        XCTAssertFalse(app.tabBars.buttons["Browse"].isHittable)
        try await unlock("0000", app: app)
        try await wait("incorrect PIN remains locked", app: app) {
            app.staticTexts["Incorrect PIN. Try again."].exists && pin.exists
        }
        attach(app, "incorrect-pin")
        try await unlock("1234", app: app)
        try await wait("unlocked Library tab", app: app) { app.tabBars.buttons["Library"].isHittable }
        app.tabBars.buttons["Library"].tap()
        try await tap(app.buttons["Accounts"].firstMatch, name: "Accounts", app: app)
        try await reveal(app.buttons["Settings"].firstMatch, app: app)
        try await tap(app.buttons["Settings"].firstMatch, name: "Settings", app: app)
        try await reveal(app.buttons["Privacy & Lock"].firstMatch, app: app)
        try await tap(app.buttons["Privacy & Lock"].firstMatch, name: "Privacy settings", app: app)
        try await tap(app.buttons["Change PIN"], name: "PIN editor", app: app)
        let newPIN = app.secureTextFields["New PIN"]
        try await wait("presented PIN editor", app: app) { newPIN.isHittable }
        newPIN.tap(); newPIN.typeText("7654")
        attach(app, "presented-editor-before-background")

        // Resume the same running process with its sheet and keyboard. Launching
        // again would miss the privacy boundary this interaction exercises.
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5))
        app.activate()
        try await wait("PIN gate above existing sheet", app: app) { pin.isHittable }
        XCTAssertFalse(newPIN.isHittable)
        attach(app, "lock-above-presented-editor")
        try await unlock("1234", app: app)
        try await wait("same editor after unlocking", app: app) { newPIN.isHittable }
        XCTAssertEqual((newPIN.value as? String)?.count, 4)
        attach(app, "editor-restored-after-unlock")
        try await tap(app.buttons["Cancel"].firstMatch, name: "cancel uncommitted PIN change", app: app)
        try await wait("privacy settings restored", app: app) { app.buttons["Change PIN"].isHittable }
    }

    private func unlock(_ value: String, app: XCUIApplication) async throws {
        let pin = app.secureTextFields["lock.pin"]
        try await wait("PIN entry", app: app) { pin.isHittable }
        pin.tap(); pin.typeText(value)
        try await tap(app.buttons["lock.unlock"], name: "unlock", app: app)
    }
    private func reveal(_ element: XCUIElement, app: XCUIApplication) async throws {
        for _ in 0..<6 {
            if element.exists && element.isHittable && app.frame.contains(element.frame) { return }
            app.swipeUp(velocity: .slow)
        }
        try await wait("visible privacy row", app: app) { element.isHittable }
    }
    private func tap(_ element: XCUIElement, name: String, app: XCUIApplication) async throws {
        try await wait(name, app: app) { element.exists && element.isEnabled && element.isHittable }
        element.tap()
    }
    private func wait(_ name: String, app: XCUIApplication, condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        attach(app, "failure-" + name)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = name; tree.lifetime = .keepAlways; add(tree)
        XCTFail("Timed out waiting for " + name); throw Failure.timeout
    }
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
    private enum Failure: Error { case timeout }
}
#endif
