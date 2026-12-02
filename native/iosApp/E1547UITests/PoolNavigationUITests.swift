#if DEBUG
import XCTest

@MainActor final class PoolNavigationUITests: XCTestCase {
    func testGalleryEdgeSwipeReturnsToTheSameScrolledPoolPosition() async throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", UUID().uuidString,
                               "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { attach(app, "pool-return-final"); app.terminate() }
        try await wait("private fixture ready", app) { tile(1000, app).isHittable }
        try await tap(app.tabBars.buttons["Library"], "Library", app)
        try await tap(app.buttons["Pools"].firstMatch, "Pools list", app)
        let pool = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "fixture reading order")).firstMatch
        try await tap(pool, "fixture pool", app)
        let poolBar = app.navigationBars["fixture reading order"]
        try await wait("pool content", app) { poolBar.isHittable && tile(1000, app).exists }
        let selected = tile(1000, app)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<8 {
            let top = poolBar.frame.maxY + 12
            let bottom = app.tabBars.firstMatch.frame.minY - 12
            if selected.frame.minY >= top && selected.frame.minY < 300 && selected.frame.maxY <= bottom { break }
            let upwards = selected.frame.minY >= 300 || selected.frame.maxY > bottom
            let startY = upwards ? bottom - 20 : top + 20
            origin.withOffset(CGVector(dx: app.frame.midX, dy: startY)).press(forDuration: 0.1,
                thenDragTo: origin.withOffset(CGVector(dx: app.frame.midX, dy: startY + (upwards ? -100 : 100))),
                withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        try await wait("scrolled second pool post", app) {
            selected.isHittable && selected.frame.minY >= poolBar.frame.maxY && selected.frame.minY < 300 &&
            selected.frame.maxY <= app.tabBars.firstMatch.frame.minY
        }
        let before = selected.frame
        attach(app, "pool-scrolled-before-gallery")
        try await tap(selected, "open selected pool post", app)
        let postBar = app.navigationBars.matching(NSPredicate(format: "identifier MATCHES %@", "Post #1[,\u{00a0}\u{202f} ]?000")).firstMatch
        try await wait("selected gallery page", app) { postBar.isHittable }
        attach(app, "pool-gallery-before-edge-swipe")
        // Exercise UIKit's interactive navigation pop, not the toolbar Back
        // button or the gallery's ordinary horizontal page gesture.
        let swipeY = (postBar.frame.maxY + app.tabBars.firstMatch.frame.minY) / 2
        origin.withOffset(CGVector(dx: app.frame.minX + 2, dy: swipeY)).press(forDuration: 0.1,
            thenDragTo: origin.withOffset(CGVector(dx: app.frame.maxX - 20, dy: swipeY)))
        try await wait("interactive pop returns to the existing pool", app) {
            poolBar.isHittable && !postBar.exists && selected.isHittable
        }
        XCTAssertEqual(selected.frame.minY, before.minY, accuracy: 2)
        XCTAssertEqual(selected.frame.height, before.height, accuracy: 2)
        attach(app, "pool-scrolled-after-edge-swipe")
    }

    private func tile(_ id: Int, _ app: XCUIApplication) -> XCUIElement {
        let value = String(id)
        return app.buttons.matching(NSPredicate(format: "label MATCHES %@",
            "Post " + value.prefix(1) + "[,\u{00a0}\u{202f} ]?" + value.dropFirst())).firstMatch
    }
    private func tap(_ element: XCUIElement, _ name: String, _ app: XCUIApplication) async throws {
        try await wait(name, app) { element.exists && element.isEnabled && !element.frame.isEmpty && app.frame.contains(element.frame) }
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
