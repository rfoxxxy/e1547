#if DEBUG
import XCTest

@MainActor final class PostQueueUITests: XCTestCase {
    func testMixedAndAllFavoriteSelectionUsesDurableQueueAndRefreshesFavorites() async throws {
        continueAfterFailure = false
        let id = UUID(), app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        let namespace = "xcui-" + id.uuidString.lowercased()
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", id.uuidString,
                               "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { attach(app, "final-queue-screen"); app.terminate() }
        let first = tile(1000, in: app)
        try await wait("fixture first post", app: app) { first.exists && first.isHittable }

        // Make a mixed selection using an actual individual native action.
        first.press(forDuration: 1)
        try await tap(app.buttons["Add to favorites"].firstMatch, name: "individual favorite", app: app)
        try await waitForMutations(1, namespace: namespace)
        first.press(forDuration: 1)
        try await tap(app.buttons["Select"].firstMatch, name: "context-menu Select", app: app)
        try await tap(app.buttons["Select All"].firstMatch, name: "select all loaded posts", app: app)
        attach(app, "mixed-favorite-selection")
        try await tap(app.buttons["Add to favorites"].firstMatch, name: "mixed bulk favorite", app: app)
        let added = try await waitForMutations(3, namespace: namespace)
        XCTAssertEqual(added.map(\.method), ["POST", "POST", "POST"])
        XCTAssertTrue(added.allSatisfy { $0.path == "/favorites.json" })
        XCTAssertEqual(Set(added.compactMap { $0.fields["post_id"] }), ["1000", "1021", "1042"])
        XCTAssertEqual(added.filter { $0.fields["post_id"] == "1000" }.count, 1)

        try await tap(app.tabBars.buttons["Favorites"], name: "Favorites tab", app: app)
        for id in [1000, 1021, 1042] { try await wait("favorited post \(id)", app: app) { tile(id, in: app).exists } }
        tile(1000, in: app).press(forDuration: 1)
        try await tap(app.buttons["Select"].firstMatch, name: "Favorites Select", app: app)
        try await tap(app.buttons["Select All"].firstMatch, name: "all favorite selection", app: app)
        try await tap(app.buttons["Remove from favorites"].firstMatch, name: "bulk unfavorite", app: app)
        let final = try await waitForMutations(6, namespace: namespace)
        XCTAssertEqual(Set(final.filter { $0.method == "DELETE" }.map(\.path)),
                       ["/favorites/1000.json", "/favorites/1021.json", "/favorites/1042.json"])
        XCTAssertEqual(final.filter { $0.method == "POST" }.count, 3)
        try await wait("Favorites refresh after queued removals", app: app) {
            [1000, 1021, 1042].allSatisfy { !tile($0, in: app).exists }
        }
        attach(app, "favorites-after-queued-removals")
        try await tap(app.tabBars.buttons["Library"], name: "Library tab", app: app)
        try await tap(app.buttons["Tasks"].firstMatch, name: "durable Tasks list", app: app)
        try await wait("completed actions in the durable queue", app: app) {
            app.staticTexts.matching(identifier: "Completed").count > 0
        }
        let data = try JSONEncoder().encode(final)
        let audit = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        audit.name = "accepted-favorite-mutations-" + namespace; audit.lifetime = .keepAlways; add(audit)
    }

    private func tile(_ id: Int, in app: XCUIApplication) -> XCUIElement {
        let value = String(id)
        let pattern = "Post " + value.prefix(1) + "[,\u{00a0}\u{202f} ]?" + value.dropFirst()
        return app.buttons.matching(NSPredicate(format: "label MATCHES %@", pattern)).firstMatch
    }
    private func tap(_ element: XCUIElement, name: String, app: XCUIApplication) async throws {
        try await wait(name, app: app) { element.exists && element.isEnabled && !element.frame.isEmpty && app.frame.contains(element.frame) }
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }
    private func wait(_ name: String, app: XCUIApplication, condition: () -> Bool) async throws {
        let until = Date().addingTimeInterval(20)
        while Date() < until {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        attach(app, "failure-" + name)
        let tree = XCTAttachment(string: app.debugDescription); tree.name = name; tree.lifetime = .keepAlways; add(tree)
        XCTFail("Timed out waiting for " + name); throw Failure.timeout
    }
    @discardableResult private func waitForMutations(_ count: Int, namespace: String) async throws -> [Mutation] {
        let until = Date().addingTimeInterval(20)
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        let client = URLSession(configuration: config)
        defer { client.invalidateAndCancel() }
        while Date() < until {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:18087/__mutations")!)
            request.setValue(namespace, forHTTPHeaderField: "X-Fixture-Session")
            request.setValue("workflow", forHTTPHeaderField: "X-Fixture-Data")
            let (data, response) = try await client.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            let values = try JSONDecoder().decode([Mutation].self, from: data)
            if values.count >= count { XCTAssertEqual(values.count, count); return values }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Timed out waiting for accepted mutation count \(count)"); throw Failure.timeout
    }
    private func attach(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
    }
    private struct Mutation: Codable { let method: String; let path: String; let fields: [String: String] }
    private enum Failure: Error { case timeout }
}
#endif
