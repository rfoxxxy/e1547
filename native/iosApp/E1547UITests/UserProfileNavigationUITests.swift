#if DEBUG
import XCTest

@MainActor final class UserProfileNavigationUITests: XCTestCase {
    func testFavoritesAndUploadsKeepScrolledCardsAfterGalleryEdgeSwipeBack() async throws {
        continueAfterFailure = false
        let id = UUID(), namespace = "xcui-" + id.uuidString.lowercased()
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", id.uuidString,
                               "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { attach(app, "profile-return-final"); app.terminate() }
        try await wait("private fixture posts", app) { tile(1000, app).isHittable }
        // The recorded posts start unfavorited. Seed only this unique synthetic
        // account through its actual native bulk action, then audit exact IDs.
        tile(1000, app).press(forDuration: 1)
        try await tap(app.buttons["Select"].firstMatch, "Select", app)
        try await tap(app.buttons["Select All"].firstMatch, "Select All", app)
        try await tap(app.buttons["Add to favorites"].firstMatch, "favorite fixture posts", app)
        var mutations: [Mutation] = []
        for _ in 0..<100 {
            mutations = try await audit(namespace)
            if mutations.count >= 3 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(mutations.count, 3)
        XCTAssertTrue(mutations.allSatisfy { $0.method == "POST" && $0.path == "/favorites.json" })
        XCTAssertEqual(Set(mutations.compactMap { $0.fields["post_id"] }), ["1000", "1021", "1042"])

        try await tap(app.buttons["Accounts"].firstMatch, "Accounts", app)
        try await tap(app.buttons["Settings"].firstMatch, "Settings", app)
        let density = app.sliders["Tile size"].firstMatch
        try await wait("native density slider", app) { density.isHittable }
        density.adjust(toNormalizedSliderPosition: 1)
        try await wait("single-column density selected", app) { density.value as? String == "240 points" }
        try await tap(app.navigationBars["Settings"].buttons.element(boundBy: 0), "back to Accounts", app)
        try await tap(app.buttons["Profile"].firstMatch, "reader profile", app)
        try await wait("reader profile ready", app) { app.navigationBars["reader"].isHittable }
        for section in ["Favorites", "Uploads"] { try await verifyReturn(section: section, app: app) }
        let finalAudit = try await audit(namespace)
        XCTAssertEqual(finalAudit.count, 3, "Profile navigation must not enqueue additional writes")
    }

    private func verifyReturn(section: String, app: XCUIApplication) async throws {
        let sectionButton = app.segmentedControls.buttons[section].firstMatch
        try await tap(sectionButton, section, app)
        try await wait("loaded " + section, app) { sectionButton.isSelected && tile(1000, app).exists }
        let profileBar = app.navigationBars["reader"]
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<10 {
            let selected = tile(1021, app)
            let top = sectionButton.frame.maxY + 12
            let bottom = app.frame.maxY - 60
            if selected.exists, selected.isHittable, selected.frame.minY >= top,
               selected.frame.minY < top + 100, selected.frame.maxY <= bottom { break }
            let upwards = !selected.exists || selected.frame.minY >= top + 100 || selected.frame.maxY > bottom
            let startY = upwards ? bottom - 20 : top + 20
            // A slow, held drag moves the cards by its own distance. A default-speed
            // drag flings these three tall cards from one end of the list to the other.
            origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: startY)).press(forDuration: 0.1,
                thenDragTo: origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: startY + (upwards ? -100 : 100))),
                withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        try await wait("scrolled " + section + " card", app) {
            let selected = tile(1021, app)
            return selected.isHittable && selected.frame.minY >= profileBar.frame.maxY && selected.frame.maxY < app.frame.maxY - 50
        }
        let selected = tile(1021, app)
        XCTAssertGreaterThan(selected.frame.width, app.frame.width * 0.7, "Three one-column cards must exceed this viewport")
        let before = selected.frame
        let visibleBefore = visibleCards(app)
        XCTAssertTrue(visibleBefore.contains(1021))
        attach(app, section + "-scrolled-before")
        try await tap(selected, "open " + section + " post", app)
        let postBar = app.navigationBars.matching(NSPredicate(format: "identifier MATCHES %@", "Post #1[,\u{00a0}\u{202f} ]?021")).firstMatch
        try await wait("profile gallery", app) { postBar.isHittable }
        let y = (postBar.frame.maxY + app.frame.maxY - 60) / 2
        origin.withOffset(CGVector(dx: app.frame.minX + 2, dy: y)).press(forDuration: 0.1,
            thenDragTo: origin.withOffset(CGVector(dx: app.frame.maxX - 20, dy: y)))
        try await wait("edge swipe returns to " + section, app) {
            profileBar.isHittable && !postBar.exists && sectionButton.isSelected && selected.isHittable
        }
        XCTAssertEqual(selected.frame.minY, before.minY, accuracy: 2)
        XCTAssertEqual(selected.frame.height, before.height, accuracy: 2)
        XCTAssertEqual(visibleCards(app), visibleBefore)
        attach(app, section + "-scrolled-after-edge-swipe")
    }
    private func tile(_ id: Int, _ app: XCUIApplication) -> XCUIElement {
        let value = String(id)
        let query = app.buttons.matching(NSPredicate(format: "label MATCHES %@",
            "Post " + value.prefix(1) + "[,\u{00a0}\u{202f} ]?" + value.dropFirst()))
        return query.allElementsBoundByIndex.first(where: \.isHittable) ?? query.firstMatch
    }
    private func visibleCards(_ app: XCUIApplication) -> Set<Int> { Set([1000, 1021, 1042].filter { tile($0, app).isHittable }) }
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
    private func audit(_ namespace: String) async throws -> [Mutation] {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:18087/__mutations")!)
        request.timeoutInterval = 10
        request.setValue(namespace, forHTTPHeaderField: "X-Fixture-Session")
        request.setValue("workflow", forHTTPHeaderField: "X-Fixture-Data")
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        let client = URLSession(configuration: config)
        defer { client.invalidateAndCancel() }
        let (data, response) = try await client.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        return try JSONDecoder().decode([Mutation].self, from: data)
    }
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
    private struct Mutation: Decodable { let method: String; let path: String; let fields: [String: String] }
    private enum Failure: Error { case timeout }
}
#endif
