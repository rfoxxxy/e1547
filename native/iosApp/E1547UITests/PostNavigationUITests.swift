#if DEBUG
import XCTest

@MainActor final class PostNavigationUITests: XCTestCase {
    func testLandscapeBrowseAndPostKeepControlsAndMediaInsideSafeAreas() async throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", UUID().uuidString,
                               "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        try await launchInPortrait(app)
        defer { XCUIDevice.shared.orientation = .portrait; app.terminate() }
        let tile = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post 1[,\u{00a0}\u{202f} ]?000")).firstMatch
        try await wait("portrait Browse", app: app) { tile.isHittable }
        XCUIDevice.shared.orientation = .landscapeLeft
        try await wait("landscape Browse", app: app) { app.frame.width > app.frame.height && tile.exists }
        // tap() waits for UIKit to become idle after rotation. An immediate
        // isHittable read can abort XCTest while the rotation snapshot is
        // still transforming, even after the window reports landscape bounds.
        for identifier in ["browse.feed.hot", "browse.feed.home"] {
            let button = app.buttons[identifier]
            button.tap()
            try await wait("landscape feed selection", app: app) { button.isSelected }
            XCTAssertGreaterThanOrEqual(button.frame.minX, app.frame.minX)
            XCTAssertLessThan(button.frame.maxX, app.buttons["Accounts"].firstMatch.frame.minX)
        }
        XCTAssertTrue(app.searchFields.firstMatch.isHittable)
        attach(app, name: "landscape-browse-safe-areas")
        tile.tap()
        let bar = app.navigationBars.matching(NSPredicate(format: "identifier MATCHES %@", "Post #1[,\u{00a0}\u{202f} ]?000")).firstMatch
        let media = app.descendants(matching: .any).matching(identifier: "post-media-1000").firstMatch
        try await wait("landscape post starts below navigation", app: app) {
            bar.isHittable && media.exists && media.images.count > 0 && media.frame.minY >= bar.frame.maxY - 1
        }
        attach(app, name: "landscape-post-safe-areas")
        bar.buttons.element(boundBy: 0).tap()
        try await wait("landscape return to original grid", app: app) { !bar.exists && tile.isHittable }
        XCUIDevice.shared.orientation = .portrait
        try await wait("portrait restored", app: app) { app.frame.height > app.frame.width && tile.isHittable }
        attach(app, name: "portrait-after-landscape-return")
    }

    func testNativeSearchKeepsTheScrolledOriginVisibleAndCancelPreservesItsPosition() async throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Persistent glass search requires iOS 26") }
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", UUID().uuidString,
                               "--e1547-ui-gallery", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        try await launchInPortrait(app)
        defer { attach(app, name: "native-search-scrolled-final"); app.terminate() }
        let tile = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post 1[,\u{00a0}\u{202f} ]?021")).firstMatch
        try await wait("second fixture post", app: app) { tile.exists }
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<8 {
            let top = app.navigationBars.firstMatch.frame.maxY + 12
            if tile.frame.minY >= top && tile.frame.minY < 300 { break }
            let bottom = app.tabBars.firstMatch.frame.minY - 12
            let start = tile.frame.minY >= 300 ? bottom - 20 : top + 20
            let end = start + (tile.frame.minY >= 300 ? -150.0 : 150.0)
            origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: start)).press(forDuration: 0.1,
                thenDragTo: origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: end)))
        }
        try await wait("scrolled origin above keyboard boundary", app: app) { tile.isHittable && tile.frame.minY < 300 }
        let before = tile.frame
        attach(app, name: "native-search-scrolled-origin")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.isHittable)
        field.tap()
        try await wait("same scrolled post visible during search", app: app) {
            field.isHittable && app.keyboards.firstMatch.isHittable && tile.isHittable &&
                tile.frame.minY >= field.frame.maxY && tile.frame.minY < app.keyboards.firstMatch.frame.minY
        }
        attach(app, name: "native-search-keeps-scrolled-content")
        app.buttons["Close"].firstMatch.tap()
        try await wait("original Browse after search Cancel", app: app) { field.isHittable && !app.keyboards.firstMatch.isHittable && tile.isHittable }
        XCTAssertEqual(tile.frame.minY, before.minY, accuracy: 2)
        XCTAssertEqual(tile.frame.height, before.height, accuracy: 2)
    }

    func testTapsNearTheSharedGridEdgeOpenTheCorrectNeighbor() async throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", UUID().uuidString,
                               "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        try await launchInPortrait(app)
        defer { app.terminate() }
        for (id, offset) in [(1000, -6.0), (1021, 6.0)] {
            let suffix = String(id).dropFirst()
            let tile = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post 1[,\u{00a0}\u{202f} ]?" + suffix)).firstMatch
            try await wait("grid post \(id)", app: app) { tile.exists && tile.isHittable }
            let point = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: app.frame.midX + offset, dy: tile.frame.midY))
            point.tap()
            let bar = app.navigationBars.matching(NSPredicate(format: "identifier MATCHES %@", "Post #1[,\u{00a0}\u{202f} ]?" + suffix)).firstMatch
            try await wait("correct adjacent post \(id)", app: app) { bar.exists && bar.isHittable }
            if id == 1000 {
                let media = app.descendants(matching: .any).matching(identifier: "post-media-1000").firstMatch
                try await wait("JPEG appears below the navigation bar", app: app) {
                    media.exists && media.images.count > 0 && media.frame.height > 100 && media.frame.minY >= bar.frame.maxY - 1
                }
            }
            attach(app, name: "grid-edge-post-\(id)")
            bar.buttons.element(boundBy: 0).tap()
            try await wait("grid after post \(id)", app: app) { !bar.exists && tile.exists && tile.isHittable }
        }
    }

    /// A post opened from the grid zooms out of its tile; the system zoom closes it with a swipe down.
    func testSwipingDownAPostOpenedFromTheGridReturnsToTheGrid() async throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", UUID().uuidString,
                               "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        try await launchInPortrait(app)
        defer { app.terminate() }
        let first = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post 1[,\u{00a0}\u{202f} ]?000")).firstMatch
        let second = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post 1[,\u{00a0}\u{202f} ]?021")).firstMatch
        try await wait("grid", app: app) { first.isHittable && second.exists }
        let before = first.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func swipeDown(from bar: XCUIElement) {
            let start = origin.withOffset(CGVector(dx: app.frame.midX, dy: bar.frame.maxY + 60))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: app.frame.height * 0.45)),
                        withVelocity: .default, thenHoldForDuration: 0)
        }

        first.tap()
        let post = app.navigationBars.matching(NSPredicate(format: "identifier MATCHES %@", "Post #1[,\u{00a0}\u{202f} ]?000")).firstMatch
        let media = app.descendants(matching: .any).matching(identifier: "post-media-1000").firstMatch
        try await wait("post 1000", app: app) { post.isHittable && media.exists && media.images.count > 0 }
        attach(app, name: "zoom-opened-post")
        swipeDown(from: post)
        try await wait("grid after swiping the post down", app: app) { !post.exists && first.isHittable }
        XCTAssertEqual(first.frame.minY, before.minY, accuracy: 2)
        attach(app, name: "zoom-swiped-back-to-grid")

        // After paging, the swipe still closes the gallery, now onto the visible post's tile.
        first.tap()
        try await wait("post 1000 again", app: app) { post.isHittable }
        let next = app.navigationBars.matching(NSPredicate(format: "identifier MATCHES %@", "Post #1[,\u{00a0}\u{202f} ]?021")).firstMatch
        let middle = origin.withOffset(CGVector(dx: app.frame.midX, dy: app.frame.midY))
        middle.withOffset(CGVector(dx: app.frame.width * 0.35, dy: 0))
            .press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: -app.frame.width * 0.35, dy: 0)))
        try await wait("paged to post 1021", app: app) { next.isHittable }
        swipeDown(from: next)
        try await wait("grid after swiping the paged post down", app: app) { !next.exists && second.exists && first.isHittable }
        attach(app, name: "zoom-swiped-back-after-paging")
    }

    /// The folded part of a long description is hidden, so a tap there must not open its links.
    func testFoldedDescriptionIgnoresTapsOnItsHiddenPart() async throws {
        continueAfterFailure = false
        let session = UUID().uuidString
        // One link long enough to fold; every hidden line belongs to it.
        let link = "\"" + Array(repeating: "Hidden fold probe words", count: 80).joined(separator: " ") + "\":[/users/42]"
        try await setDescription(link, post: 1000, namespace: "xcui-" + session.lowercased())
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", session,
                               "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        try await launchInPortrait(app)
        defer { app.terminate() }
        let tile = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post 1[,\u{00a0}\u{202f} ]?000")).firstMatch
        try await wait("grid", app: app) { tile.isHittable }
        tile.tap()
        let post = app.navigationBars.matching(NSPredicate(format: "identifier MATCHES %@", "Post #1[,\u{00a0}\u{202f} ]?000")).firstMatch
        try await wait("post 1000", app: app) { post.isHittable }
        let showMore = app.buttons["Show more"].firstMatch
        let bottom = { app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame.minY : app.frame.maxY }
        for _ in 0..<12 where !(showMore.isHittable && showMore.frame.maxY < bottom() - 80) { app.swipeUp(velocity: .slow) }
        try await wait("folded description", app: app) { showMore.isHittable && showMore.frame.maxY < bottom() - 80 }
        // Beside the borderless button lies the hidden continuation of the link.
        let point = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: (showMore.frame.maxX + app.frame.maxX) / 2, dy: showMore.frame.midY))
        attach(app, name: "folded-description")
        point.tap()
        try await Task.sleep(for: .seconds(2))
        XCTAssertFalse(app.navigationBars["reader"].exists, "A hidden link must not open")
        XCTAssertTrue(post.isHittable)
        attach(app, name: "folded-description-after-hidden-tap")
        // The same spot opens the link once the description is expanded.
        showMore.tap()
        try await wait("expanded description", app: app) { app.buttons["Show less"].firstMatch.exists }
        point.tap()
        try await wait("visible link opens", app: app) { app.navigationBars["reader"].isHittable }
    }

    func testLongPressOpensSelectedPostBelowNavigationAndReturnKeepsScrolledPosition() async throws {
        try await verifyScrolledReturn(theme: "light", contextMenu: true)
    }

    func testOrdinaryPostReturnRetainsSearchAppearanceAfterScrolling() async throws {
        for theme in ["light", "dark"] {
            try await verifyScrolledReturn(theme: theme, contextMenu: false)
        }
    }

    func testInteractivePostReturnAndCancellationKeepTheNativeSearchState() async throws {
        try await verifyScrolledReturn(theme: "dark", contextMenu: false, interactive: true)
    }

    private func verifyScrolledReturn(theme: String, contextMenu: Bool, interactive: Bool = false) async throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", UUID().uuidString,
                               "--e1547-ui-gallery", "-appearance.theme", theme, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        try await launchInPortrait(app)
        defer { app.terminate() }
        let tile = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post 1[,\u{00a0}\u{202f} ]?021")).firstMatch
        try await wait("second fixture post", app: app) { tile.exists }

        // The comic list has enough real content to collapse Browse's header.
        // Keep the selected row fully between navigation and the tab bar.
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<8 {
            let top = app.navigationBars.firstMatch.frame.maxY + 12
            let bottom = app.tabBars.firstMatch.frame.minY - 12
            if tile.frame.minY >= top && tile.frame.maxY <= bottom { break }
            let upwards = tile.frame.maxY > bottom
            let startY = upwards ? bottom - 20 : top + 20
            let endY = startY + (upwards ? -150.0 : 150.0)
            origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: startY))
                .press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: endY)))
        }
        try await wait("fully visible scrolled post", app: app) {
            tile.isHittable && tile.frame.minY >= app.navigationBars.firstMatch.frame.maxY &&
                tile.frame.maxY <= app.tabBars.firstMatch.frame.minY
        }
        let before = tile.frame
        let searchFrame = app.searchFields.firstMatch.frame
        let homeFrame = app.buttons["browse.feed.home"].frame
        XCTAssertTrue(app.searchFields.firstMatch.isHittable)
        attach(app, name: theme + "-scrolled-browse-before")
        if contextMenu {
            tile.press(forDuration: 1)
            let open = app.buttons["Open post"].firstMatch
            try await wait("native post context menu", app: app) { open.exists && open.isHittable }
            open.tap()
        } else { tile.tap() }

        let navigation = app.navigationBars.matching(NSPredicate(format: "identifier MATCHES %@", "Post #1[,\u{00a0}\u{202f} ]?021")).firstMatch
        try await wait("selected post 1021", app: app) { navigation.exists && navigation.isHittable }
        let media = app.descendants(matching: .any).matching(identifier: "post-media-1021").firstMatch
        try await wait("selected media below navigation", app: app) {
            media.exists && media.frame.height > 100 && media.frame.minY >= navigation.frame.maxY - 1
        }
        // This recorded post intentionally has no compatible MP4. Its native
        // unsupported-media content has horizontal margins, just like other
        // ContentUnavailableView states; only the top safe-area boundary is
        // relevant here. Playback/image rendering has separate media probes.
        XCTAssertGreaterThanOrEqual(media.frame.minY, navigation.frame.maxY - 1)
        attach(app, name: "selected-post-initial-geometry")
        if interactive {
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let edge = origin.withOffset(CGVector(dx: 2, dy: app.frame.midY))
            edge.press(forDuration: 0.1,
                thenDragTo: origin.withOffset(CGVector(dx: app.frame.width * 0.22, dy: app.frame.midY)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
            try await wait("cancelled edge swipe stays in post", app: app) { navigation.isHittable && media.isHittable }
            XCTAssertFalse(app.searchFields.firstMatch.isHittable)
            attach(app, name: "cancelled-post-return-keeps-detail")
            edge.press(forDuration: 0.1,
                thenDragTo: origin.withOffset(CGVector(dx: app.frame.width * 0.95, dy: app.frame.midY)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
        } else { navigation.buttons.element(boundBy: 0).tap() }
        try await wait("returned to the same scrolled post", app: app) { tile.exists && tile.isHittable && !navigation.exists }
        XCTAssertEqual(tile.frame.minY, before.minY, accuracy: 2)
        XCTAssertEqual(tile.frame.height, before.height, accuracy: 2)
        XCTAssertTrue(app.searchFields.firstMatch.isHittable)
        XCTAssertEqual(app.searchFields.firstMatch.frame.minY, searchFrame.minY, accuracy: 1)
        XCTAssertEqual(app.searchFields.firstMatch.frame.width, searchFrame.width, accuracy: 1)
        XCTAssertEqual(app.buttons["browse.feed.home"].frame.minX, homeFrame.minX, accuracy: 1)
        attach(app, name: theme + "-scrolled-browse-after-return")
    }

    private func launchInPortrait(_ app: XCUIApplication) async throws {
        // A failed rotation assertion can bypass the test body's Swift defer.
        // Each new journey establishes its own orientation before measuring it.
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        try await wait("portrait launch", app: app) { app.frame.height > app.frame.width }
    }
    /// Edits the fixture post before launch through the fixture's own post edit endpoint.
    private func setDescription(_ text: String, post: Int, namespace: String) async throws {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:18087/posts/\(post).json")!)
        request.httpMethod = "PUT"; request.timeoutInterval = 10
        request.setValue("Basic " + Data("reader:test-key".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        request.setValue(namespace, forHTTPHeaderField: "X-Fixture-Session")
        request.setValue("workflow", forHTTPHeaderField: "X-Fixture-Data")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents(); form.queryItems = [URLQueryItem(name: "post[description]", value: text)]
        request.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        let client = URLSession(configuration: config)
        defer { client.invalidateAndCancel() }
        let (_, response) = try await client.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }
    private func wait(_ name: String, app: XCUIApplication, condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        attach(app, name: "failure-" + name)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "UI tree at " + name; tree.lifetime = .keepAlways; add(tree)
        XCTFail("Timed out waiting for " + name)
        throw Timeout.failed
    }
    private func attach(_ app: XCUIApplication, name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name; image.lifetime = .keepAlways; add(image)
    }
    private enum Timeout: Error { case failed }
}
#endif
