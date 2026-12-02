#if DEBUG
import Foundation
import XCTest

/// Bounded P8 interactions not established by the model/parser suites. Product
/// state changes only through native controls; HTTP helpers only read the unique
/// loopback fixture namespace and its accepted-mutation audit.
@MainActor final class FeatureParityUITests: XCTestCase {
    private var runningApp: XCUIApplication?
    private let origin = URL(string: "http://127.0.0.1:18087")!

    func testScrolledPostTagActionResetsOriginAndPersistsHomeAcrossRelaunch() async throws {
        continueAfterFailure = false
        let fixture = try await launch(persistent: true, gallery: true), app = fixture.app
        defer { attach(app, "scrolled-tag-home-final"); app.terminate(); runningApp = nil }
        let first = tile(1000, in: app)
        let initialFrame = first.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: app.frame.height * 0.7))
        let end = origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: app.frame.height * 0.7 - 140))
        start.press(forDuration: 0.1, thenDragTo: end)
        try await wait("Browse has actually scrolled", app) {
            first.isHittable && (first.frame.minY < initialFrame.minY - 20 || first.frame.height < initialFrame.height - 20)
        }
        // The first card is partly above the viewport after scrolling. Open
        // the fully visible next card instead of requiring that clipped card
        // to fit inside the screen just for the test's tap helper.
        try await tap(tile(1021, in: app), "open scrolled Home post", app)
        try await visible(postBar(1021, in: app), "scrolled post detail", app)
        // This tag is present on all three fixture posts, so a smaller result
        // set cannot accidentally clamp the scroll offset to zero for us.
        // The horizontal gallery preloads both neighbors. Select the tag
        // belonging to the current page, not its offscreen predecessor.
        let tag = try XCTUnwrap(app.buttons.matching(identifier: "tag 1").allElementsBoundByIndex.first {
            $0.frame.minX >= app.frame.minX && $0.frame.maxX <= app.frame.maxX
        })
        try await reveal(tag, "shared general tag", app)
        tag.press(forDuration: 1)
        try await tap(app.buttons["Tag information"].firstMatch, "open tag information", app)
        try await visible(app.navigationBars["tag 1"], "tag information", app)
        try await tap(app.buttons["Add to current search"].firstMatch, "apply tag to Home", app)
        try await wait("Home at the beginning of its changed query", app) {
            !postBar(1021, in: app).exists && first.isHittable &&
                abs(first.frame.minY - initialFrame.minY) <= 2
        }
        try await searchValue("tag_1", in: app)
        app.terminate(); app.launch()
        try await visible(tile(1000, in: app), "Home after tag-action relaunch", app)
        try await searchValue("tag_1", in: app)
    }

    func testHomeQuerySurvivesRelaunchWithoutSavingDraftOrHotQuery() async throws {
        continueAfterFailure = false
        let fixture = try await launch(persistent: true), app = fixture.app
        defer { attach(app, "persistent-home-query-final"); app.terminate(); runningApp = nil }
        var field = try await activeSearch(in: app)
        try await tap(field, "edit Home query", app)
        field.typeText("id:1000")
        try await tap(app.keyboards.buttons["Search"], "commit Home query", app)
        try await wait("committed Home results", app) {
            field.value as? String == "id:1000" && !app.keyboards.firstMatch.isHittable && tile(1000, in: app).isHittable
        }

        app.terminate(); app.launch()
        field = try await activeSearch(in: app)
        try await wait("Home query restored after process relaunch", app) {
            field.value as? String == "id:1000" && tile(1000, in: app).isHittable && !tile(1042, in: app).exists
        }
        try await tap(field, "start an unsubmitted draft", app)
        field.typeText(" unsent_tag")
        app.terminate(); app.launch()
        field = try await activeSearch(in: app)
        try await searchValue("id:1000", in: app)

        try await tap(app.buttons["browse.feed.hot"], "open independent Hot feed", app)
        field = try await activeSearch(in: app)
        try await tap(field, "edit Hot query", app)
        try await tap(field.buttons["Clear text"], "clear Hot order", app)
        field.typeText("id:1042")
        try await tap(app.keyboards.buttons["Search"], "commit Hot query", app)
        try await visible(tile(1042, in: app), "Hot results", app)
        app.terminate(); app.launch()
        field = try await activeSearch(in: app)
        try await searchValue("id:1000", in: app)
        XCTAssertTrue(app.buttons["browse.feed.home"].isSelected)

        try await tap(field, "clear persisted Home query", app)
        try await tap(field.buttons["Clear text"], "empty Home query", app)
        try await tap(app.buttons["search.filters.disclosure"].firstMatch, "open explicit submit for empty query", app)
        try await tap(app.buttons["Search"].firstMatch, "commit empty Home query", app)
        try await visible(tile(1042, in: app), "empty query restores all posts", app)
        app.terminate(); app.launch()
        field = try await activeSearch(in: app)
        try await visible(tile(1042, in: app), "empty Home query survives relaunch", app)
        XCTAssertTrue(["", "Search tags"].contains(field.value as? String ?? "unexpected"))
        let mutations = try await audit(fixture.namespace, phase: "persistent-home")
        XCTAssertTrue(mutations.isEmpty)
    }

    func testNativeBrowseSearchKeepsTheSameScreenAndCancelRestoresTheQuery() async throws {
        continueAfterFailure = false
        let fixture = try await launch(), app = fixture.app
        defer { attach(app, "native-search-final"); app.terminate(); runningApp = nil }
        let before = tile(1000, in: app).frame
        let field = try await activeSearch(in: app)
        try await tap(field, "focus native search", app)
        field.typeText("unsent_tag")
        try await searchValue("unsent_tag", in: app)
        XCTAssertFalse(app.navigationBars["Search"].exists, "Searching does not create a Search destination")
        XCTAssertTrue(tile(1000, in: app).isHittable)
        let cancel = app.buttons["Close"].firstMatch.exists ? app.buttons["Close"].firstMatch : app.buttons["Cancel"].firstMatch
        try await tap(cancel, "cancel native search", app)
        try await visible(tile(1000, in: app), "unchanged Browse after Cancel", app)
        XCTAssertEqual(tile(1000, in: app).frame.minY, before.minY, accuracy: 2)
        let restored = try await activeSearch(in: app)
        XCTAssertTrue(["", "Search tags"].contains(restored.value as? String ?? "unexpected"))
        let mutations = try await audit(fixture.namespace, phase: "native-search")
        XCTAssertTrue(mutations.isEmpty)
    }

    func testExpandedSearchSubmissionKeepsTypedExpression() async throws {
        continueAfterFailure = false
        let fixture = try await launch(), app = fixture.app
        defer { attach(app, "submitted-search"); app.terminate(); runningApp = nil }
        let expression = "tag_1 -tag_999"
        let search = try await activeSearch(in: app)
        try await tap(search, "native search", app); search.typeText(expression)
        try await searchValue(expression, in: app)
        try await tap(app.buttons["search.filters.disclosure"].firstMatch, "expand filters", app)
        try await wait("expanded search action", app) { !app.keyboards.firstMatch.isHittable && app.buttons["Search"].firstMatch.isHittable }
        try await tap(app.buttons["Search"].firstMatch, "submit expression", app)
        try await visible(tile(1000, in: app), "submitted results", app)
        XCTAssertTrue(search.isHittable, "Submit keeps the existing native field visible")
        XCTAssertEqual(search.value as? String, expression)
        try await searchValue(expression, in: app)
    }

    func testKeyboardSubmissionRetainsTheFieldAndSupportsAnotherQuery() async throws {
        continueAfterFailure = false
        let fixture = try await launch(), app = fixture.app
        defer { attach(app, "keyboard-submit-final"); app.terminate(); runningApp = nil }
        let field = try await activeSearch(in: app)
        try await tap(field, "edit native search", app)
        field.typeText("id:1000")
        try await tap(app.keyboards.buttons["Search"], "keyboard submit", app)
        try await wait("committed query remains visible with results", app) {
            field.isHittable && field.value as? String == "id:1000" &&
                !app.keyboards.firstMatch.isHittable && tile(1000, in: app).isHittable && !tile(1042, in: app).exists
        }
        attach(app, "keyboard-submit-keeps-native-field")
        try await tap(field, "edit again without reopening search", app)
        try await tap(field.buttons["Clear text"], "clear previous query", app)
        field.typeText("id:1042")
        try await tap(app.keyboards.buttons["Search"], "submit edited query", app)
        try await wait("edited query reaches the same results surface", app) {
            field.isHittable && field.value as? String == "id:1042" &&
                !app.keyboards.firstMatch.isHittable && tile(1042, in: app).isHittable && !tile(1000, in: app).exists
        }
        try await tap(field, "start an unsubmitted edit", app)
        field.typeText(" unsent")
        let cancel = app.buttons["Close"].firstMatch.exists ? app.buttons["Close"].firstMatch : app.buttons["Cancel"].firstMatch
        try await tap(cancel, "cancel unsubmitted edit", app)
        try await visible(tile(1042, in: app), "last submitted results survive Cancel", app)
        let restored = try await activeSearch(in: app)
        XCTAssertEqual(restored.value as? String, "id:1042")
    }

    func testSearchDisclosureRangePreservesExpressionAndTagActionUpdatesOriginatingBrowse() async throws {
        continueAfterFailure = false
        let fixture = try await launch()
        let app = fixture.app
        defer { attach(app, "search-tag-final"); app.terminate(); runningApp = nil }
        let initial = "tag_1 -tag_999 order:score"
        let search = try await activeSearch(in: app)
        try await tap(search, "native tag search", app)
        search.typeText(initial)
        try await searchValue(initial, in: app)

        let disclosure = app.buttons["search.filters.disclosure"].firstMatch
        try await tap(disclosure, "prefix filter disclosure", app)
        try await wait("filters replace the keyboard", app) {
            disclosure.label == "Hide search filters" && !app.keyboards.firstMatch.isHittable
        }
        let score = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", "Score", "Score,")).firstMatch
        try await tap(score, "Score range", app)
        try await visible(app.navigationBars["Score"], "range editor", app)
        let comparison = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Comparison,")).firstMatch
        try await wait("range comparison", app) { comparison.isHittable }
        comparison.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        try await tap(app.buttons["Between"].firstMatch, "Between comparison", app)
        try await wait("two native range sliders", app) { visibleSliders(in: app).count == 2 }
        visibleSliders(in: app)[0].adjust(toNormalizedSliderPosition: 0.3)
        visibleSliders(in: app)[1].adjust(toNormalizedSliderPosition: 0.7)
        try await wait("range sliders change the visible fields", app) {
            guard let lower = (app.textFields["Minimum"].value as? String).flatMap(Int.init),
                  let upper = (app.textFields["Maximum"].value as? String).flatMap(Int.init) else { return false }
            return lower != 20 && upper != 100
        }
        // Use the displayed stepped input: the observed iOS 26 drag landed on
        // 40/60 for the requested normalized positions. The contract here is
        // native control/field agreement and exact query round-trip.
        let minimum = try XCTUnwrap(Int(try XCTUnwrap(app.textFields["Minimum"].value as? String)))
        let maximum = try XCTUnwrap(Int(try XCTUnwrap(app.textFields["Maximum"].value as? String)))
        XCTAssertNotEqual(minimum, 20); XCTAssertNotEqual(maximum, 100)
        XCTAssertTrue((0...100).contains(minimum)); XCTAssertTrue((0...100).contains(maximum))
        XCTAssertLessThan(minimum, maximum)
        XCTAssertEqual(minimum % 10, 0); XCTAssertEqual(maximum % 10, 0)
        let sliders = visibleSliders(in: app)
        XCTAssertEqual(sliders.count, 2)
        XCTAssertEqual(sliderPercent(sliders[0]), minimum)
        XCTAssertEqual(sliderPercent(sliders[1]), maximum)
        try await tap(app.buttons["Apply"].firstMatch, "apply range", app)
        try await wait("range editor dismisses", app) { !app.navigationBars["Score"].exists }
        let submitted = initial + " score:\(minimum)..\(maximum)"
        try await searchValue(submitted, in: app)
        try await tap(score, "reopen saved range", app)
        try await visible(app.navigationBars["Score"], "saved range editor", app)
        XCTAssertEqual(app.textFields["Minimum"].value as? String, String(minimum))
        XCTAssertEqual(app.textFields["Maximum"].value as? String, String(maximum))
        XCTAssertTrue(app.buttons["Comparison, Between"].exists)
        try await tap(app.navigationBars["Score"].buttons["Cancel"], "cancel without changing saved range", app)
        try await wait("range cancel dismisses", app) { !app.navigationBars["Score"].exists }
        try await searchValue(submitted, in: app)
        attach(app, "expanded-search-preserves-tags")

        try await tap(disclosure, "collapse prefix filters", app)
        try await wait("collapse restores keyboard", app) {
            disclosure.label == "Show search filters" && app.keyboards.firstMatch.isHittable
        }
        try await searchValue(submitted, in: app)
        try await tap(disclosure, "reopen prefix filters", app)
        try await wait("expanded footer", app) { !app.keyboards.firstMatch.isHittable && app.buttons["Search"].firstMatch.isHittable }
        try await tap(app.buttons["Search"].firstMatch, "submit same search draft", app)
        try await visible(tile(1000, in: app), "searched fixture post", app)
        try await searchValue(submitted, in: app)

        try await tap(tile(1000, in: app), "open searched post", app)
        try await visible(postBar(1000, in: app), "post detail", app)
        // The first artist in the immutable post1000 fixture is tag_32. The UI
        // replaces underscores for presentation, while query mutation retains them.
        let artist = app.buttons["tag 32"].firstMatch
        try await reveal(artist, "artist tag", app)
        artist.press(forDuration: 1)
        try await tap(app.buttons["Tag information"].firstMatch, "artist tag information", app)
        try await visible(app.navigationBars["tag 32"], "tag information sheet", app)
        try await tap(app.buttons["Add to current search"].firstMatch, "originating-search tag action", app)
        try await wait("originating Browse after tag edit", app) {
            app.tabBars.buttons["Browse"].isSelected && !postBar(1000, in: app).exists && tile(1000, in: app).isHittable
        }
        try await searchValue(submitted + " tag_32", in: app)
        XCTAssertFalse(app.navigationBars["Search"].isHittable, "The tag action updates its origin instead of opening a replacement search route")
        let mutations = try await audit(fixture.namespace, phase: "search-and-tag")
        XCTAssertTrue(mutations.isEmpty)
    }

    func testLockedTopicPreventsWritingAndOwnedReplyEditAndReportUseExactContracts() async throws {
        continueAfterFailure = false
        let fixture = try await launch()
        let app = fixture.app
        defer { attach(app, "forum-final"); app.terminate(); runningApp = nil }
        let original = try JSONDecoder().decode(Reply.self, from: await read("/forum_posts/1224.json", namespace: fixture.namespace))
        let locked = try JSONDecoder().decode(Topic.self, from: await read("/forum_topics/1168.json", namespace: fixture.namespace))
        XCTAssertEqual(original.id, 1224); XCTAssertEqual(original.topic_id, 1140); XCTAssertEqual(original.creator_id, 42)
        XCTAssertTrue(locked.is_locked)
        try await tap(app.tabBars.buttons["Library"], "Library tab", app)
        try await tap(app.buttons["Forum"].firstMatch, "Forum", app)
        try await tap(topicRow("Title 2", in: app), "locked fixture topic", app)
        try await visible(app.navigationBars["Title 2"], "locked topic", app)
        try await visible(app.staticTexts["This topic is locked. New replies and edits are unavailable."].firstMatch, "locked explanation", app)
        XCTAssertFalse(app.buttons["Write reply"].exists, "A normal member must not be offered a write to a locked topic")
        let lockedAudit = try await audit(fixture.namespace, phase: "locked-topic")
        XCTAssertTrue(lockedAudit.isEmpty)
        try await back(from: "Title 2", in: app)
        try await tap(topicRow("Title 1", in: app), "unlocked fixture topic", app)
        try await visible(app.navigationBars["Title 1"], "unlocked topic", app)
        try await visible(app.buttons["Write reply"].firstMatch, "unlocked reply action", app)
        try await openFirstMessageActions(app)
        try await tap(app.buttons["Edit"].firstMatch, "owned reply Edit", app)
        try await visible(app.navigationBars["Edit reply"], "owned reply composer", app)
        let editor = app.textViews["Message text"].firstMatch
        try await visible(editor, "reply editor", app)
        XCTAssertEqual(editor.value as? String, original.body)
        editor.tap()
        let insertion = "\nParity reply " + fixture.id.uuidString.lowercased() + ".\nSecond line remains exact.\n"
        editor.typeText(insertion)
        let expected = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(expected.contains(insertion))
        XCTAssertEqual(expected.replacingOccurrences(of: insertion, with: ""), original.body)
        try await tap(app.buttons["Send"].firstMatch, "explicit reply edit Send", app)
        try await wait("reply composer dismisses", app) { !app.navigationBars["Edit reply"].exists && app.navigationBars["Title 1"].isHittable }
        let edits = try await waitForMutations(1, namespace: fixture.namespace)
        XCTAssertEqual(edits[0].method, "PATCH"); XCTAssertEqual(edits[0].path, "/forum_posts/1224.json")
        XCTAssertEqual(edits[0].fields, ["forum_post[body]": expected])
        let updated = try JSONDecoder().decode(Reply.self, from: await read("/forum_posts/1224.json", namespace: fixture.namespace))
        XCTAssertEqual(updated.body, expected); XCTAssertEqual(updated.creator_id, 42)

        try await openFirstMessageActions(app)
        try await tap(app.buttons["Report"].firstMatch, "report the same reply", app)
        try await visible(app.navigationBars["Report"], "reply report form", app)
        try await visible(app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "Item #1[,\u{00a0}\u{202f} ]?224")).firstMatch, "exact report target", app)
        let sendReport = app.buttons["Send report"].firstMatch
        XCTAssertFalse(sendReport.isEnabled, "A report with no reason must not submit")
        let reason = "Synthetic forum report " + fixture.id.uuidString.lowercased()
        let field = try await editableField("Describe the issue", in: app)
        try await reveal(field, "report reason", app)
        field.tap(); field.typeText(reason)
        try await enteredText(reason, in: app)
        try await tap(sendReport, "explicit report Send", app)
        try await wait("ticket-only 302 returns to topic", app) { !app.navigationBars["Report"].exists && app.navigationBars["Title 1"].isHittable }
        let accepted = try await waitForMutations(2, namespace: fixture.namespace)
        XCTAssertEqual(accepted[1].method, "POST"); XCTAssertEqual(accepted[1].path, "/tickets")
        XCTAssertEqual(accepted[1].fields, ["ticket[qtype]": "forum", "ticket[disp_id]": "1224", "ticket[reason]": reason])
        XCTAssertFalse(accepted.contains { $0.path == "/post_flags.json" || ($0.method == "POST" && $0.path == "/forum_posts.json") })
        _ = try await audit(fixture.namespace, phase: "owned-edit-and-report")
    }

    func testLocalSubscriptionConvertsToBookmarkAndHistoryReopensAndDeletesOnlyItsEntry() async throws {
        continueAfterFailure = false
        let fixture = try await launch()
        let app = fixture.app
        defer { attach(app, "follows-history-final"); app.terminate(); runningApp = nil }
        let expression = "tag_1 rating:s"
        let title = "Parity follow " + String(fixture.id.uuidString.lowercased().prefix(8))
        try await tap(app.tabBars.buttons["Follows"], "Follows tab", app)
        try await tap(app.buttons["Add expression"].firstMatch, "add subscription", app)
        try await visible(app.navigationBars["Add expression"], "new follow editor", app)
        let tags = app.textFields["Tags or search expression"].firstMatch
        try await tap(tags, "follow expression", app); tags.typeText(expression)
        let titleField = app.textFields["Title"].firstMatch
        try await tap(titleField, "follow title", app); titleField.typeText(title)
        try await enteredText(expression, in: app)
        try await enteredText(title, in: app)
        try await tap(app.buttons["Save"].firstMatch, "save local subscription", app)
        let follow = namedRow(title, in: app)
        try await visible(follow, "saved subscription", app)
        follow.press(forDuration: 1)
        try await tap(app.buttons["Bookmark"].firstMatch, "convert subscription to bookmark", app)
        try await wait("subscription removed from Follows", app) { !namedRow(title, in: app).exists && app.staticTexts["No subscriptions"].exists }
        try await tap(app.tabBars.buttons["Library"], "Library tab", app)
        try await tap(app.buttons["Bookmarks"].firstMatch, "Bookmarks", app)
        try await visible(namedRow(title, in: app), "converted bookmark preserves title", app)
        try await tap(namedRow(title, in: app), "open saved expression", app)
        try await visible(app.navigationBars["Search"], "saved-expression search", app)
        try await searchValue(expression, in: app)
        try await visible(tile(1000, in: app), "loaded saved-expression results", app)
        try await back(from: "Search", in: app)
        try await visible(app.navigationBars["Bookmarks"], "return to Bookmarks", app)
        let bookmark = namedRow(title, in: app)
        try await visible(bookmark, "bookmark to delete", app)
        bookmark.press(forDuration: 1)
        try await tap(app.buttons["Delete"].firstMatch, "delete only bookmark", app)
        try await visible(app.staticTexts["No bookmarks"].firstMatch, "empty Bookmarks", app)
        try await back(from: "Bookmarks", in: app)
        try await tap(app.buttons["History"].firstMatch, "History", app)
        try await visible(app.navigationBars["History"], "history list", app)
        var relative = URLComponents(); relative.path = "/posts"; relative.queryItems = [URLQueryItem(name: "tags", value: expression)]
        let link = try XCTUnwrap(relative.string)
        let history = namedRow(link, in: app)
        try await visible(history, "recorded saved-expression visit", app)
        try await tap(history, "reopen history expression", app)
        try await visible(app.navigationBars["Search"], "history search route", app)
        try await searchValue(expression, in: app)
        try await visible(tile(1000, in: app), "reloaded history results", app)
        try await back(from: "Search", in: app)
        try await visible(app.navigationBars["History"], "history after revisit", app)
        try await visible(namedRow(link, in: app), "unchanged history entry", app)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", link)).count, 1, "The exact revisit within three minutes must not duplicate its entry")
        namedRow(link, in: app).press(forDuration: 1)
        try await tap(app.buttons["Delete"].firstMatch, "delete selected history entry", app)
        try await wait("only matching history removed", app) { !namedRow(link, in: app).exists && app.staticTexts["/posts"].exists }
        let localAudit = try await audit(fixture.namespace, phase: "local-follows-history")
        XCTAssertTrue(localAudit.isEmpty, "Follows, bookmarks and history remain local; no remote mutations or notifications are requested")
    }

    private struct Fixture { let id: UUID; let namespace: String; let app: XCUIApplication }
    private func launch(persistent: Bool = false, gallery: Bool = false) async throws -> Fixture {
        let id = UUID(), namespace = "xcui-" + id.uuidString.lowercased()
        let initial = try await mutations(namespace: namespace)
        XCTAssertTrue(initial.isEmpty)
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", id.uuidString, "--e1547-ui-queue", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if persistent { app.launchArguments.append("--e1547-ui-persistent") }
        if gallery { app.launchArguments.append("--e1547-ui-gallery") }
        runningApp = app; app.launch()
        do {
            try await visible(tile(1000, in: app), "isolated Browse ready", app)
            attachJSON(["fixtureSession": namespace, "identityID": id.uuidString, "fixtureData": "workflow", "fixtureScenario": "normal"], name: "fixture-namespace")
            return Fixture(id: id, namespace: namespace, app: app)
        } catch { app.terminate(); runningApp = nil; throw error }
    }
    private func tile(_ id: Int, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post " + grouped(id))).firstMatch
    }
    private func postBar(_ id: Int, in app: XCUIApplication) -> XCUIElement {
        app.navigationBars.matching(NSPredicate(format: "identifier MATCHES %@", "Post #" + grouped(id))).firstMatch
    }
    private func grouped(_ id: Int) -> String {
        let value = String(id)
        return String(value.dropLast(3)) + "[,\u{00a0}\u{202f} ]?" + String(value.suffix(3))
    }
    private func namedRow(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }
    private func topicRow(_ title: String, in app: XCUIApplication) -> XCUIElement { namedRow(title, in: app) }
    private func visibleSliders(in app: XCUIApplication) -> [XCUIElement] {
        app.sliders.allElementsBoundByIndex.filter { $0.isHittable && app.frame.contains($0.frame) }
    }
    private func sliderPercent(_ slider: XCUIElement) -> Int? {
        guard let text = slider.value as? String,
              let number = Double(text.filter { $0.isNumber || $0 == "." }), number.isFinite else { return nil }
        return Int(number.rounded())
    }
    private func enteredText(_ expected: String, in app: XCUIApplication) async throws {
        // SwiftUI's vertical TextField may change AX type and drop its
        // placeholder identifier after editing. Resolve the current input by
        // its unique full value instead of retaining the pre-edit query.
        let query = app.descendants(matching: .any).matching(NSPredicate(format: "value == %@", expected))
        try await wait("exact entered text", app) {
            query.allElementsBoundByIndex.contains {
                ($0.elementType == .textField || $0.elementType == .textView) && $0.isHittable && !$0.frame.isEmpty
            }
        }
        let fields = query.allElementsBoundByIndex.filter {
            ($0.elementType == .textField || $0.elementType == .textView) && $0.isHittable
        }
        XCTAssertEqual(fields.count, 1)
        XCTAssertEqual(try XCTUnwrap(fields.first).value as? String, expected)
    }
    private func activeSearch(in app: XCUIApplication) async throws -> XCUIElement {
        if !app.searchFields.allElementsBoundByIndex.contains(where: \.isHittable) {
            let native = app.buttons["Search"].firstMatch
            if !native.isHittable {
                app.scrollViews.firstMatch.swipeDown(velocity: .slow)
            }
            try await wait("search control on the current page", app) {
                app.searchFields.allElementsBoundByIndex.contains(where: \.isHittable) || native.isHittable
            }
            if !app.searchFields.allElementsBoundByIndex.contains(where: \.isHittable) {
                try await tap(native, "native search entry", app)
            }
        }
        try await wait("active native search field", app) { app.searchFields.allElementsBoundByIndex.contains(where: \.isHittable) }
        return try XCTUnwrap(app.searchFields.allElementsBoundByIndex.first(where: \.isHittable))
    }
    private func searchValue(_ value: String, in app: XCUIApplication) async throws {
        let reopen = !app.searchFields.allElementsBoundByIndex.contains(where: \.isHittable)
        if reopen { _ = try await activeSearch(in: app) }
        try await wait("exact search expression: " + value, app) {
            app.searchFields.allElementsBoundByIndex.contains { $0.isHittable && $0.value as? String == value }
        }
        if reopen {
            let close = app.buttons["Close"].firstMatch.exists ? app.buttons["Close"].firstMatch : app.buttons["Cancel"].firstMatch
            // A native drawer revealed by pulling is still inactive; reading
            // its query does not create a Cancel action or summon a keyboard.
            if close.exists && close.isHittable { try await tap(close, "close query inspection", app) }
            try await wait("return to source list", app) { !app.keyboards.firstMatch.isHittable }
        }
    }
    private func editableField(_ label: String, in app: XCUIApplication) async throws -> XCUIElement {
        try await wait(label, app) { app.textFields[label].exists || app.textViews[label].exists }
        return app.textFields[label].exists ? app.textFields[label] : app.textViews[label]
    }
    private func openFirstMessageActions(_ app: XCUIApplication) async throws {
        // Oldest-first fixture replies start with the owned1224 record. The
        // accepted PATCH/Report target audit below independently proves ownership.
        let menu = app.buttons["Message actions"].firstMatch
        try await reveal(menu, "owned reply actions", app, requireHittable: false)
        menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }
    private func back(from title: String, in app: XCUIApplication) async throws {
        try await tap(app.navigationBars[title].buttons.element(boundBy: 0), "native Back from " + title, app)
    }
    private func tap(_ element: XCUIElement, _ name: String, _ app: XCUIApplication) async throws {
        try await wait(name, app) { element.exists && element.isEnabled && element.isHittable && app.frame.contains(element.frame) }
        element.tap()
    }
    private func visible(_ element: XCUIElement, _ name: String, _ app: XCUIApplication) async throws {
        try await wait(name, app) { element.exists && element.isHittable }
    }
    private func reveal(_ element: XCUIElement, _ name: String, _ app: XCUIApplication, requireHittable: Bool = true) async throws {
        for _ in 0..<12 {
            let keyboard = app.keyboards.firstMatch
            let bottom = keyboard.isHittable ? keyboard.frame.minY : app.frame.maxY - 86
            if element.exists, !element.frame.isEmpty, (!requireHittable || element.isHittable), app.frame.contains(element.frame), element.frame.maxY <= bottom { return }
            let top = app.navigationBars.allElementsBoundByIndex.filter(\.isHittable).map(\.frame.maxY).max() ?? 100
            let startY = bottom - 20, endY = top + 25
            XCTAssertGreaterThan(startY, endY)
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: startY)).press(forDuration: 0.1,
                thenDragTo: origin.withOffset(CGVector(dx: app.frame.maxX - 12, dy: endY)))
            try await Task.sleep(for: .milliseconds(150))
        }
        try await wait(name, app) {
            let keyboard = app.keyboards.firstMatch
            let bottom = keyboard.isHittable ? keyboard.frame.minY : app.frame.maxY - 86
            return element.exists && !element.frame.isEmpty && (!requireHittable || element.isHittable) && app.frame.contains(element.frame) && element.frame.maxY <= bottom
        }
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
    private struct Mutation: Codable { let method: String; let path: String; let fields: [String: String] }
    private struct Reply: Decodable { let id: Int; let topic_id: Int; let creator_id: Int; let body: String }
    private struct Topic: Decodable { let id: Int; let is_locked: Bool }
    private enum Failure: Error { case timeout, unexpectedResponse }
    @discardableResult private func audit(_ namespace: String, phase: String) async throws -> [Mutation] {
        let data = try await read("/__mutations", namespace: namespace)
        attachJSON(["fixtureSession": namespace, "phase": phase, "acceptedMutations": try JSONSerialization.jsonObject(with: data)], name: "audit-" + phase)
        return try JSONDecoder().decode([Mutation].self, from: data)
    }
    private func mutations(namespace: String) async throws -> [Mutation] { try JSONDecoder().decode([Mutation].self, from: await read("/__mutations", namespace: namespace)) }
    private func waitForMutations(_ count: Int, namespace: String) async throws -> [Mutation] {
        let until = Date().addingTimeInterval(20)
        while Date() < until {
            let values = try await mutations(namespace: namespace)
            if values.count >= count { XCTAssertEqual(values.count, count); return values }
            try await Task.sleep(for: .milliseconds(100))
        }
        if let app = runningApp { attach(app, "mutation-timeout") }
        XCTFail("Timed out waiting for accepted local mutations"); throw Failure.timeout
    }
    private func read(_ path: String, namespace: String) async throws -> Data {
        precondition(["/__mutations", "/forum_posts/1224.json", "/forum_topics/1168.json"].contains(path))
        var request = URLRequest(url: origin.appending(path: path))
        request.httpMethod = "GET"; request.timeoutInterval = 10
        request.setValue(namespace, forHTTPHeaderField: "X-Fixture-Session")
        request.setValue("workflow", forHTTPHeaderField: "X-Fixture-Data")
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        let client = URLSession(configuration: config, delegate: FeatureParityNoRedirects(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let (data, response) = try await client.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.host == "127.0.0.1", response.url?.port == 18087 else { throw Failure.unexpectedResponse }
        return data
    }
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
    private func attachJSON(_ value: [String: Any], name: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) else { return }
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}

private final class FeatureParityNoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}
#endif
