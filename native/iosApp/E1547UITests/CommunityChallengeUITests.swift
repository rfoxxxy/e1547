#if DEBUG
import Foundation
import XCTest

/// A separate UI-test runner. The only out-of-process HTTP calls are read-only
/// fixture audit reads; editing, verification and retry all use native UI input.
@MainActor final class CommunityChallengeUITests: XCTestCase {
    private let baseURL = URL(string: "http://127.0.0.1:18087")!
    private let postID = 1000
    private let commentID = 1077
    private var app: XCUIApplication?

    func testOwnedCommentDraftSurvivesBrowserChallengeAndExplicitRetryCommitsOnePatch() async throws {
        continueAfterFailure = false
        let id = UUID()
        let namespace = "xcui-" + id.uuidString.lowercased()
        let insertedText = "\nRetained edit \(id.uuidString.lowercased()).\nSecond line stays exact.\n"
        let manifest: [String: Any] = [
            "fixtureOrigin": baseURL.absoluteString,
            "fixtureSession": namespace,
            "fixtureData": "workflow",
            "fixtureScenario": "challenge-write",
            "identityID": id.uuidString,
            "account": "reader",
            "accountID": 42,
            "postID": postID,
            "commentID": commentID,
            "insertedText": insertedText,
            "defaultsSuite": "me.alexsyw.e1547.ui-fixture." + namespace,
            "auditMeaning": "Accepted mutations; the rejected challenge attempt is not logged by /__mutations.",
        ]
        attachJSON(manifest, name: "fixture-namespace")
        let baseline = try await audit(namespace: namespace, phase: "before-launch")
        XCTAssertTrue(baseline.isEmpty, "The unique test namespace must start without accepted writes")
        let owned = try await readComment(namespace: namespace)
        XCTAssertEqual(owned.id, commentID)
        XCTAssertEqual(owned.post_id, postID)
        XCTAssertEqual(owned.creator_id, 42)

        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        self.app = app
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", id.uuidString,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer {
            let screen = XCTAttachment(screenshot: app.screenshot())
            screen.name = "final-ui-" + namespace; screen.lifetime = .keepAlways; add(screen)
            app.terminate()
        }

        // Navigate through production controls; no injected navigation path.
        try await tap(app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post 1[,\u{00a0}\u{202f} ]?000")).firstMatch, name: "fixture post tile")
        try await visible(app.navigationBars.matching(NSPredicate(format: "identifier MATCHES %@", "Post #1[,\u{00a0}\u{202f} ]?000")).firstMatch, name: "selected post detail")
        let comments = app.buttons["Comments"].firstMatch
        try await reveal(comments, name: "post Comments action", in: app)
        comments.tap()
        try await visible(app.navigationBars.matching(NSPredicate(format: "identifier MATCHES %@", "Post #1[,\u{00a0}\u{202f} ]?000 comments")).firstMatch, name: "comments page")
        // Workflow fixture has exactly one comment for post1000, owned by reader42.
        let actions = app.buttons.matching(identifier: "Message actions")
        let action = actions.firstMatch
        // iOS 18 exposes a non-hittable accessibility wrapper around Menu's
        // underlying button. Use the visible control's center, then require
        // the native menu to actually appear before continuing.
        try await wait("owned comment actions") {
            action.exists && !action.frame.isEmpty && app.frame.contains(action.frame)
        }
        XCTAssertEqual(actions.count, 1, "The menu must target the known owned fixture comment")
        action.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        try await tap(app.buttons["Edit"].firstMatch, name: "owned comment Edit")
        try await visible(app.navigationBars["Edit comment"], name: "edit composer")

        let editor = app.textViews["Message text"].firstMatch
        try await visible(editor, name: "native DText text editor")
        XCTAssertEqual(editor.value as? String, owned.body)
        editor.tap()
        // Edit with real native input without relying on the simulator's
        // hardware keyboard layout to interpret a Select All shortcut.
        editor.typeText(insertedText)
        let expected = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(expected.contains(insertedText))
        XCTAssertEqual(expected.replacingOccurrences(of: insertedText, with: ""), owned.body)
        attachJSON(["fixtureSession": namespace, "expectedBody": expected], name: "entered-draft")
        try await exactText(expected, in: editor)
        try await tap(app.buttons["Send"].firstMatch, name: "initial explicit Send")
        let verification = app.buttons["Verify in browser"].firstMatch
        try await reveal(verification, name: "challenge recovery action", in: app, above: app.buttons["Send"].firstMatch)
        try await tap(verification, name: "challenge recovery action")
        try await visible(app.navigationBars["Verify access"], name: "challenge browser")

        let browser = app.webViews.firstMatch
        try await visible(browser, name: "actual WKWebView")
        // Do not replace this tap with URLSession, evaluateJavaScript, or cookie injection.
        try await tap(browser.links["Complete fixture verification"].firstMatch, name: "WKWebView /verify link")
        try await visible(browser.staticTexts["Verified"].firstMatch, name: "verified browser document")
        try await tap(app.buttons["Continue"].firstMatch, name: "accept browser cookies")
        try await visible(app.navigationBars["Edit comment"], name: "retained composer after challenge")
        try await exactText(expected, in: editor)
        try await enabled(app.buttons["Send"].firstMatch, name: "Send after same-identity recovery")

        let beforeRetry = try await audit(namespace: namespace, phase: "after-verify-before-explicit-retry")
        XCTAssertTrue(beforeRetry.isEmpty, "Recovery must not replay a write automatically")
        app.buttons["Send"].firstMatch.tap()
        try await wait("composer dismissal") { !app.navigationBars["Edit comment"].exists }
        try await visible(app.navigationBars.matching(NSPredicate(format: "identifier MATCHES %@", "Post #1[,\u{00a0}\u{202f} ]?000 comments")).firstMatch, name: "comments after accepted edit")

        let accepted = try await audit(namespace: namespace, phase: "after-explicit-retry")
        XCTAssertEqual(accepted.count, 1, "One accepted edit; no automatic duplicate and no create fallback")
        let mutation = try XCTUnwrap(accepted.first)
        XCTAssertEqual(mutation.method, "PATCH")
        XCTAssertEqual(mutation.path, "/comments/1077.json")
        XCTAssertEqual(mutation.fields, ["comment[body]": expected])
        XCTAssertFalse(accepted.contains { $0.method == "POST" }, "Editing must never fall back to create")
        let updated = try await readComment(namespace: namespace)
        XCTAssertEqual(updated.id, commentID)
        XCTAssertEqual(updated.creator_id, 42)
        XCTAssertEqual(updated.body, expected)
        attachJSON(["fixtureSession": namespace, "commentID": updated.id, "persistedBody": updated.body], name: "persisted-comment")
    }

    private func tap(_ element: XCUIElement, name: String) async throws {
        try await enabled(element, name: name)
        element.tap()
    }
    private func visible(_ element: XCUIElement, name: String) async throws {
        try await wait(name) { element.exists && element.isHittable }
    }
    private func enabled(_ element: XCUIElement, name: String) async throws {
        try await wait(name) { element.exists && element.isHittable && element.isEnabled }
    }
    private func exactText(_ expected: String, in editor: XCUIElement) async throws {
        try await wait("exact retained draft") { editor.exists && editor.value as? String == expected }
        XCTAssertEqual(editor.value as? String, expected)
    }
    private func reveal(_ element: XCUIElement, name: String, in app: XCUIApplication, above footer: XCUIElement? = nil) async throws {
        // XCTest can call a row hittable when only a few points remain visible
        // above the keyboard. Scroll the entire row clear of the footer first.
        func revealed() -> Bool {
            element.exists && element.isHittable && (footer == nil || element.frame.maxY <= footer!.frame.minY)
        }
        for _ in 0..<8 {
            if revealed() { return }
            if let footer {
                // Form's reported frame extends behind the keyboard. Its default
                // swipe starts there, so use the actual unobscured right gutter.
                let form = app.collectionViews.element(boundBy: app.collectionViews.count - 1)
                let top = app.navigationBars.allElementsBoundByIndex.filter(\.isHittable).map(\.frame.maxY).max() ?? form.frame.minY
                let startY = footer.frame.minY - 16
                let endY = top + 24
                XCTAssertGreaterThan(startY, endY)
                let origin = app.coordinate(withNormalizedOffset: .zero)
                let start = origin.withOffset(CGVector(dx: form.frame.maxX - 10, dy: startY))
                let end = origin.withOffset(CGVector(dx: form.frame.maxX - 10, dy: endY))
                start.press(forDuration: 0.1, thenDragTo: end)
            } else { app.swipeUp() }
            try await Task.sleep(for: .milliseconds(150))
        }
        try await wait(name, condition: revealed)
    }
    private func wait(_ name: String, condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        if let app {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "UI tree at " + name; tree.lifetime = .keepAlways; add(tree)
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = "UI at " + name; image.lifetime = .keepAlways; add(image)
        }
        XCTFail("Timed out waiting for " + name)
        throw HarnessError.timeout
    }

    private struct Mutation: Decodable { let method: String; let path: String; let fields: [String: String] }
    private struct Comment: Decodable { let id: Int; let post_id: Int; let creator_id: Int; let body: String }
    private enum HarnessError: Error { case timeout, unexpectedResponse }
    private func audit(namespace: String, phase: String) async throws -> [Mutation] {
        let data = try await read("/__mutations", namespace: namespace)
        attachJSON(["fixtureSession": namespace, "phase": phase,
                    "acceptedMutations": try JSONSerialization.jsonObject(with: data)], name: "audit-" + phase)
        return try JSONDecoder().decode([Mutation].self, from: data)
    }
    private func readComment(namespace: String) async throws -> Comment {
        let data = try await read("/comments/1077.json", namespace: namespace)
        return try JSONDecoder().decode(Comment.self, from: data)
    }
    private func read(_ path: String, namespace: String) async throws -> Data {
        precondition(path == "/__mutations" || path == "/comments/1077.json")
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = "GET"
        request.setValue(namespace, forHTTPHeaderField: "X-Fixture-Session")
        request.setValue("workflow", forHTTPHeaderField: "X-Fixture-Data")
        request.timeoutInterval = 10
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        let client = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let (data, response) = try await client.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.url?.host == "127.0.0.1", response.url?.port == 18087 else { throw HarnessError.unexpectedResponse }
        return data
    }
    private func attachJSON(_ value: [String: Any], name: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return }
        let attachment = XCTAttachment(string: text)
        attachment.name = name + ".json"; attachment.lifetime = .keepAlways; add(attachment)
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
#endif
