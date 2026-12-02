#if DEBUG
import Foundation
import XCTest

@MainActor final class SelectionSourcesUITests: XCTestCase {
    func testSelectAllTogglesWithoutLeavingSelectionAndSourceLinkCopiesThroughNativeMenu() async throws {
        continueAfterFailure = false
        let id = UUID(), namespace = "xcui-" + id.uuidString.lowercased()
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", id.uuidString,
                               "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { attach(app, "selection-sources-final"); app.terminate() }
        XCUIDevice.shared.orientation = .portrait
        try await wait("portrait selection viewport", app) { app.frame.height > app.frame.width }
        try await visible(tile(1000, app), "fixture Browse", app)
        tile(1000, app).press(forDuration: 1)
        try await tap(app.buttons["Select"].firstMatch, "post menu Select", app)
        let browse = app.navigationBars.firstMatch
        try await tap(browse.buttons["Select All"], "select all loaded posts", app)
        try await wait("all three posts selected", app) {
            app.staticTexts["3 selected"].exists && browse.buttons["Deselect All"].exists
        }
        attach(app, "all-selected")
        try await tap(browse.buttons["Deselect All"], "deselect all loaded posts", app)
        try await wait("empty selection keeps its mode", app) {
            app.staticTexts["0 selected"].exists && browse.buttons["Select All"].exists && browse.buttons["Cancel"].exists
        }
        XCTAssertFalse(app.buttons["Add to favorites"].firstMatch.isEnabled)
        attach(app, "deselected-mode-retained")
        try await tap(tile(1042, app), "select one post after Deselect All", app)
        try await wait("tap still selects instead of navigating", app) {
            app.staticTexts["1 selected"].exists && browse.buttons["Cancel"].exists
        }
        XCTAssertFalse(postBar(1042, app).exists)
        try await tap(browse.buttons["Cancel"], "leave selection explicitly", app)
        try await wait("selection footer dismissed", app) { !app.staticTexts["1 selected"].exists }

        try await tap(tile(1000, app), "open source post", app)
        try await visible(postBar(1000, app), "post detail", app)
        // This is an immutable synthetic source from the recorded post1000
        // fixture. Never open it, inspect the host clipboard, or seed a paste.
        let source = "https://x.com/user_1/user_2/123456"
        let sourceLink = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", source))
            .matching(NSPredicate(format: "elementType == %d OR elementType == %d", XCUIElement.ElementType.link.rawValue, XCUIElement.ElementType.button.rawValue)).firstMatch
        try await reveal(sourceLink, "source URL", app)
        sourceLink.press(forDuration: 1)
        try await visible(app.buttons["Open"].firstMatch, "source menu preserves Open", app)
        try await tap(app.buttons["Copy link"].firstMatch, "copy source URL", app)
        try await wait("source menu dismisses", app) { !app.buttons["Copy link"].firstMatch.exists }
        attach(app, "source-copied")
        try await tap(postBar(1000, app).buttons.element(boundBy: 0), "native Back", app)
        try await visible(app.buttons["browse.feed.home"], "Browse after source copy", app)

        // Verify the actual native Copy result by pasting only into an empty
        // field of this same private fixture. The draft is canceled, not saved.
        try await tap(app.tabBars.buttons["Follows"], "Follows", app)
        try await tap(app.buttons["Add expression"].firstMatch, "temporary local draft", app)
        let editor = app.navigationBars["Add expression"]
        try await visible(editor, "local draft sheet", app)
        let title = app.textFields["Title"].firstMatch
        try await tap(title, "empty fixture title", app)
        XCTAssertTrue((title.value as? String).map { $0.isEmpty || $0 == "Title" } == true)
        title.press(forDuration: 1)
        try await wait("native Paste action", app) { paste(in: app).exists && paste(in: app).isHittable }
        try await tap(paste(in: app), "paste copied source into fixture draft", app)
        try await wait("exact copied URL appears in fixture draft", app) { title.value as? String == source }
        attach(app, "exact-source-paste")
        try await tap(editor.buttons["Cancel"], "discard temporary fixture draft", app)
        try await wait("draft dismissed", app) { !editor.exists }
        try await assertNoMutations(namespace)
    }

    private func tile(_ id: Int, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post " + grouped(id))).firstMatch
    }
    private func postBar(_ id: Int, _ app: XCUIApplication) -> XCUIElement {
        app.navigationBars.matching(NSPredicate(format: "identifier MATCHES %@", "Post #" + grouped(id))).firstMatch
    }
    private func grouped(_ id: Int) -> String {
        let value = String(id)
        return String(value.dropLast(3)) + "[,\u{00a0}\u{202f} ]?" + String(value.suffix(3))
    }
    private func paste(in app: XCUIApplication) -> XCUIElement {
        let item = app.menuItems["Paste"].firstMatch
        return item.exists ? item : app.buttons["Paste"].firstMatch
    }
    private func visible(_ element: XCUIElement, _ name: String, _ app: XCUIApplication) async throws {
        try await wait(name, app) { element.exists && element.isHittable && !element.frame.isEmpty }
    }
    private func tap(_ element: XCUIElement, _ name: String, _ app: XCUIApplication) async throws {
        try await wait(name, app) {
            element.exists && element.isEnabled && !element.frame.isEmpty && app.frame.contains(element.frame)
        }
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }
    private func reveal(_ element: XCUIElement, _ name: String, _ app: XCUIApplication) async throws {
        for _ in 0..<12 {
            let scroll = app.scrollViews.containing(.other, identifier: "post-media-1000").firstMatch
            try await visible(scroll, "source post scroll area", app)
            // The post page scrolls under the floating tab bar; a drag that starts
            // on the bar (or the home indicator) never reaches the scroll view.
            var viewport = scroll.frame.intersection(app.frame)
            let tabBar = app.tabBars.firstMatch
            if tabBar.exists, !tabBar.frame.isEmpty { viewport.size.height = max(0, min(viewport.maxY, tabBar.frame.minY) - viewport.minY) }
            let bottom = viewport.maxY - 20
            if element.exists, element.isHittable, !element.frame.isEmpty,
               viewport.contains(element.frame), element.frame.maxY < bottom { return }
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: viewport.maxX - 12, dy: bottom)).press(forDuration: 0.1,
                thenDragTo: origin.withOffset(CGVector(dx: viewport.maxX - 12, dy: viewport.minY + 25)))
            try await Task.sleep(for: .milliseconds(150))
        }
        try await visible(element, name, app)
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
    private func assertNoMutations(_ namespace: String) async throws {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:18087/__mutations")!)
        request.timeoutInterval = 10
        request.setValue(namespace, forHTTPHeaderField: "X-Fixture-Session")
        request.setValue("workflow", forHTTPHeaderField: "X-Fixture-Data")
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        let client = URLSession(configuration: config, delegate: SelectionSourcesNoRedirects(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let (data, response) = try await client.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(response.url?.host, "127.0.0.1"); XCTAssertEqual(response.url?.port, 18087)
        XCTAssertTrue(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]]).isEmpty)
        let audit = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        audit.name = "selection-copy-no-mutations-" + namespace; audit.lifetime = .keepAlways; add(audit)
    }
    private func attach(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
    }
    private enum Failure: Error { case timeout }
}

private final class SelectionSourcesNoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}
#endif
