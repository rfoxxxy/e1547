#if DEBUG
import Foundation
import XCTest

/// F11 acceptance through the production editor. Network helpers only read the
/// unique loopback namespace; every draft, verification and write uses real UI.
@MainActor final class PostEditingUITests: XCTestCase {
    private let origin = URL(string: "http://127.0.0.1:18087")!

    func testFocusedReasonRemainsInsideFormAfterChallengeReturn() async throws {
        continueAfterFailure = false
        let fixture = try await launch(challenge: true), app = fixture.app
        defer { finish(fixture, name: "focused-reason-after-challenge-final") }
        let original = try await post(fixture)
        XCTAssertNotEqual(original.relationships.parent_id, 1021)
        let reason = "  Synthetic post edit " + String(fixture.id.uuidString.lowercased().prefix(8)) + "  "
        try await openEditor(app)
        try await replace("post.edit.parent", with: "1021", in: app)
        try await replace("post.edit.reason", with: reason, in: app)
        try await tap(app.buttons["Save"].firstMatch, "request challenged save", in: app)
        let verify = app.buttons["Verify in browser"].firstMatch
        try await reveal(verify, in: app)
        try await tap(verify, "verify challenged save", in: app)
        try await wait("verification browser", in: app) { app.navigationBars["Verify access"].isHittable }
        let browser = app.webViews.firstMatch
        try await tap(browser.links["Complete fixture verification"].firstMatch, "actual browser verification link", in: app)
        try await wait("browser verified", in: app) { browser.staticTexts["Verified"].firstMatch.isHittable }
        try await tap(app.buttons["Continue"].firstMatch, "return to focused editor", in: app)
        try await settledEditorAfterVerification(in: app)

        // Inspect the untouched returned position, before any reveal, focus
        // change, or corrective gesture can conceal footer overlap.
        let field = input("post.edit.reason", in: app)
        let form = try XCTUnwrap(editorForm(in: app))
        let visible = form.frame.intersection(viewport(app))
        XCTAssertTrue(app.keyboards.firstMatch.isHittable)
        XCTAssertTrue(valueMatches(field, reason))
        XCTAssertTrue(field.isHittable && visible.contains(field.frame),
                      "The restored focused Reason field must fit above the Save footer: field \(field.frame), visible Form \(visible)")
        field.typeText("!")
        XCTAssertTrue(valueMatches(field, reason + "!"), "Typing must continue in the same restored field")
        let mutations = try await audit(fixture, phase: "focused-reason-return-without-retry")
        XCTAssertTrue(mutations.isEmpty, "Browser verification must not replay the rejected write")
    }

    func testSourcesStaysVisibleAfterSwitchingFromParentToURLKeyboard() async throws {
        continueAfterFailure = false
        let fixture = try await launch(), app = fixture.app
        defer { finish(fixture, name: "sources-focus-final") }
        try await openEditor(app)
        try await replace("post.edit.parent", with: "1021", in: app)
        let sources = input("post.edit.sources", in: app)
        try await reveal(sources, in: app, editable: true)
        try await stableInput(sources, in: app)
        let original = try XCTUnwrap(sources.value as? String)
        attach(app, name: "sources-before-focus")
        attachJSON(["field": String(describing: sources.frame), "viewport": String(describing: viewport(app))], name: "sources-before-focus-geometry")
        visiblePoint(sources, in: app).tap()

        // Observe the native keyboard transition without scrolling or changing
        // focus afterward. A corrective test gesture must not hide a UI jump.
        var lastField: CGRect?, lastViewport: CGRect?, stableSince: Date?
        try await wait("settled URL keyboard and Sources frame", in: app) {
            let urlKey = app.keyboards.firstMatch.descendants(matching: .any).matching(NSPredicate(format: "label == %@", ".com")).firstMatch
            guard urlKey.exists, sources.exists else { stableSince = nil; return false }
            let field = sources.frame, area = viewport(app)
            if field != lastField || area != lastViewport {
                lastField = field; lastViewport = area; stableSince = Date(); return false
            }
            guard let stableSince else { stableSince = Date(); return false }
            return Date().timeIntervalSince(stableSince) >= 0.4
        }
        attach(app, name: "sources-after-focus-without-scroll")
        attachJSON(["field": String(describing: sources.frame), "viewport": String(describing: viewport(app))], name: "sources-after-focus-geometry")
        XCTAssertTrue(sources.isHittable && editableFrameIsVisible(sources.frame, in: viewport(app)), "Focusing Sources must keep the complete field above the keyboard and Save footer")
        let insertion = "https://example.invalid/focus-" + String(fixture.id.uuidString.lowercased().prefix(8)) + "\n"
        sources.typeText(insertion)
        let entered = try XCTUnwrap(sources.value as? String)
        XCTAssertTrue(entered.contains(insertion))
        XCTAssertEqual(entered.replacingOccurrences(of: insertion, with: ""), original)
        let mutations = try await audit(fixture, phase: "source-keyboard-switch")
        XCTAssertTrue(mutations.isEmpty)
    }

    func testUnchangedPostAndReasonOnlySaveDismissWithoutWriting() async throws {
        continueAfterFailure = false
        let fixture = try await launch()
        let app = fixture.app
        defer { finish(fixture, name: "no-change-final") }
        let original = try await post(fixture)
        try await openEditor(app)
        attach(app, name: "unchanged-editor-before-save")
        try await saveAndDismiss(app)
        let unchangedAudit = try await audit(fixture, phase: "unchanged-save")
        XCTAssertTrue(unchangedAudit.isEmpty)

        try await openEditor(app)
        try await replace("post.edit.reason", with: "Reason alone must not write", in: app)
        try await saveAndDismiss(app)
        let reasonAudit = try await audit(fixture, phase: "reason-only-save")
        let unchanged = try await post(fixture)
        XCTAssertTrue(reasonAudit.isEmpty)
        XCTAssertEqual(unchanged, original)
    }

    func testEveryPostFieldAndPreviewSaveExactPayloadThenClearOptionalFields() async throws {
        continueAfterFailure = false
        let fixture = try await launch()
        let app = fixture.app
        defer { finish(fixture, name: "every-field-final") }
        let original = try await post(fixture)
        let draft = Draft(id: fixture.id, original: original)
        try await openEditor(app)
        try await enter(draft, in: app)
        // The upper field remains reachable while the lower reason input owns
        // keyboard focus. Scroll the Form gutter, not its trailing scrollbar.
        try await previewEditors(draft, in: app)
        try await preview(draft, in: app)
        let previewAudit = try await audit(fixture, phase: "preview-before-save")
        XCTAssertTrue(previewAudit.isEmpty)
        try await saveAndDismiss(app)
        let accepted = try await audit(fixture, phase: "every-field-save")
        XCTAssertEqual(accepted, [Mutation(method: "PUT", path: "/posts/1000.json", fields: draft.fields(original: original))])
        let persisted = try await assertPersisted(draft, fixture: fixture)

        // Reopen through the same production action, then explicitly clear the
        // optional fields. A cleared parent is a present empty form value.
        try await openEditor(app)
        try await assertDraft(draft, in: app, reason: "", tags: persisted.orderedTags)
        try await replace("Message text", with: "", in: app)
        try await replace("post.edit.parent", with: "", in: app)
        try await replace("post.edit.sources", with: "", in: app)
        try await saveAndDismiss(app)
        let clearedAudit = try await audit(fixture, phase: "clear-optional-fields")
        XCTAssertEqual(clearedAudit, accepted + [Mutation(method: "PUT", path: "/posts/1000.json", fields: [
            "post[description]": "", "post[parent_id]": "",
            "post[source_diff]": draft.sources.map { "-" + $0 }.joined(separator: "\n"),
        ])])
        let cleared = try await post(fixture)
        XCTAssertEqual(cleared.description, "")
        XCTAssertNil(cleared.relationships.parent_id)
        XCTAssertEqual(cleared.sources, [])
        XCTAssertEqual(cleared.rating, draft.rating)
        XCTAssertEqual(Set(cleared.tags.values.flatMap { $0 }), Set(draft.tags))
    }

    func testEveryDraftFieldSurvivesChallengeAndExplicitRetryWritesExactlyOnce() async throws {
        continueAfterFailure = false
        let fixture = try await launch(challenge: true)
        let app = fixture.app
        defer { finish(fixture, name: "challenge-retry-final") }
        let original = try await post(fixture)
        let draft = Draft(id: fixture.id, original: original)
        try await openEditor(app)
        try await enter(draft, in: app)
        try await tap(app.buttons["Save"].firstMatch, "first explicit Save", in: app)
        let verify = app.buttons["Verify in browser"].firstMatch
        try await reveal(verify, in: app)
        try await wait("failed write retains editor", in: app) {
            app.navigationBars["Edit post"].isHittable && verify.isHittable && app.buttons["Save"].firstMatch.isEnabled
        }
        let rejectedAudit = try await audit(fixture, phase: "rejected-write")
        let rejectedPost = try await post(fixture)
        XCTAssertTrue(rejectedAudit.isEmpty)
        XCTAssertEqual(rejectedPost, original, "The rejected request must not update the server record")
        try await assertDraft(draft, in: app)
        try await reveal(verify, in: app)
        try await tap(verify, "verify failed post write", in: app)
        try await wait("verification browser", in: app) { app.navigationBars["Verify access"].isHittable }
        let browser = app.webViews.firstMatch
        try await tap(browser.links["Complete fixture verification"].firstMatch, "actual browser verification link", in: app)
        try await wait("browser verified", in: app) { browser.staticTexts["Verified"].firstMatch.isHittable }
        try await tap(app.buttons["Continue"].firstMatch, "accept browser cookies", in: app)
        try await settledEditorAfterVerification(in: app)
        try await assertDraft(draft, in: app)
        try await preview(draft, in: app)
        let verifiedAudit = try await audit(fixture, phase: "verified-before-retry")
        let beforeRetry = try await post(fixture)
        XCTAssertTrue(verifiedAudit.isEmpty, "Verification must not automatically replay the write")
        XCTAssertEqual(beforeRetry, original)
        try await saveAndDismiss(app)
        let accepted = try await audit(fixture, phase: "explicit-retry")
        XCTAssertEqual(accepted, [Mutation(method: "PUT", path: "/posts/1000.json", fields: draft.fields(original: original))])
        try await assertPersisted(draft, fixture: fixture)
    }

    private struct Draft {
        let title: String
        let description: String
        let tags: [String]
        let rating = "q"
        let parent = "1021"
        let sources: [String]
        let reason: String
        init(id: UUID, original: Post) {
            let token = String(id.uuidString.lowercased().prefix(8))
            title = "Post edit " + token
            description = "[b]" + title + "[/b]\n\nSecond line stays exact."
            tags = ["tag_1", "tag_32", "ui_edit_" + token]
            sources = [original.sources[1], "https://example.invalid/" + token + "?a=1&b=two"]
            reason = "  Synthetic post edit " + token + "  "
        }
        func fields(original: Post) -> [String: String] {
            [
                "post[tag_string_diff]": (original.orderedTags.filter { !tags.contains($0) }.map { "-" + $0 }
                    + tags.filter { !original.orderedTags.contains($0) }).joined(separator: " "),
                "post[source_diff]": (original.sources.filter { !sources.contains($0) }.map { "-" + $0 }
                    + sources.filter { !original.sources.contains($0) }).joined(separator: "\n"),
                "post[description]": description, "post[rating]": rating, "post[parent_id]": parent,
                "post[edit_reason]": reason.trimmingCharacters(in: .whitespacesAndNewlines),
            ]
        }
    }
    private func enter(_ draft: Draft, in app: XCUIApplication) async throws {
        try await replace("Message text", with: draft.description, in: app)
        try await replace("post.edit.tags", with: draft.tags.joined(separator: " "), in: app)
        let rating = app.buttons["post.edit.rating"].firstMatch
        try await reveal(rating, in: app)
        try await tap(rating, "rating picker", in: app)
        try await wait("rating choices", in: app) {
            app.buttons["Questionable"].firstMatch.isHittable || app.menuItems["Questionable"].firstMatch.isHittable
        }
        let choice = app.menuItems["Questionable"].firstMatch.isHittable ? app.menuItems["Questionable"].firstMatch : app.buttons["Questionable"].firstMatch
        try await tap(choice, "Questionable rating", in: app)
        try await replace("post.edit.parent", with: draft.parent, in: app)
        try await replace("post.edit.sources", with: draft.sources.joined(separator: "\n"), in: app)
        try await replace("post.edit.reason", with: draft.reason, in: app)
    }
    private func assertDraft(_ draft: Draft, in app: XCUIApplication, reason: String? = nil, tags: [String]? = nil) async throws {
        for (identifier, value) in [
            ("Message text", draft.description), ("post.edit.tags", (tags ?? draft.tags).joined(separator: " ")),
            ("post.edit.parent", draft.parent), ("post.edit.sources", draft.sources.joined(separator: "\n")),
            ("post.edit.reason", reason ?? draft.reason),
        ] {
            try await reveal(input(identifier, in: app), in: app, editable: true, searchUpwards: identifier == "Message text")
            try await wait("retained " + identifier, in: app) { valueMatches(input(identifier, in: app), value) }
        }
        let rating = app.buttons["post.edit.rating"].firstMatch
        // The preceding reason field is below Rating. iOS 26 may remove the
        // offscreen row from AX, so its absent frame cannot choose direction.
        try await reveal(rating, in: app, searchUpwards: true)
        XCTAssertTrue((rating.value as? String == "Questionable") || rating.label.contains("Questionable"))
    }
    private func previewEditors(_ draft: Draft, in app: XCUIApplication) async throws {
        let descriptionPreview = app.segmentedControls.buttons["Preview"].firstMatch
        try await reveal(descriptionPreview, in: app, searchUpwards: true)
        try await tap(descriptionPreview, "DText Preview", in: app)
        try await wait("rendered description preview", in: app) { app.staticTexts[draft.title].firstMatch.isHittable }
        try await tap(app.segmentedControls.buttons["Write"].firstMatch, "return to DText Write", in: app)
        XCTAssertTrue(valueMatches(input("Message text", in: app), draft.description))
        let tagsPreview = app.segmentedControls.buttons["Preview changes"].firstMatch
        try await reveal(tagsPreview, in: app)
        try await tap(tagsPreview, "tag metadata preview", in: app)
        let newTag = app.staticTexts[draft.tags[2].replacingOccurrences(of: "_", with: " ")].firstMatch
        try await reveal(newTag, in: app)
        XCTAssertTrue(newTag.isHittable)
        let edit = app.segmentedControls.buttons["Edit"].firstMatch
        try await reveal(edit, in: app, searchUpwards: true)
        try await tap(edit, "return to tag input", in: app)
        XCTAssertTrue(valueMatches(input("post.edit.tags", in: app), draft.tags.joined(separator: " ")))
    }
    private func preview(_ draft: Draft, in app: XCUIApplication) async throws {
        let action = app.buttons["post.edit.preview"].firstMatch
        try await reveal(action, in: app)
        try await tap(action, "preview complete post draft", in: app)
        try await wait("post preview", in: app) { app.navigationBars["Preview changes"].isHittable }
        for text in [draft.title, "Second line stays exact.", draft.tags.joined(separator: " ")] + draft.sources {
            let value = app.staticTexts[text].firstMatch
            try await reveal(value, in: app)
            XCTAssertTrue(value.isHittable, "Preview must show the entered value: " + text)
        }
        let parent = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "Parent post #1[,\u{00a0}\u{202f} ]?021")).firstMatch
        try await reveal(parent, in: app)
        XCTAssertTrue(parent.isHittable)
        let rating = app.staticTexts["Rating, Q"].firstMatch
        try await reveal(rating, in: app, searchUpwards: true)
        XCTAssertTrue(rating.isHittable)
        attach(app, name: "draft-preview")
        try await tap(app.buttons["Done"].firstMatch, "close post preview", in: app)
        try await wait("editor after preview", in: app) { app.navigationBars["Edit post"].isHittable }
    }
    @discardableResult private func assertPersisted(_ draft: Draft, fixture: Fixture) async throws -> Post {
        let updated = try await post(fixture)
        XCTAssertEqual(updated.id, 1000)
        XCTAssertEqual(updated.description, draft.description)
        XCTAssertEqual(updated.rating, draft.rating)
        XCTAssertEqual(updated.relationships.parent_id, 1021)
        XCTAssertEqual(updated.sources, draft.sources)
        XCTAssertEqual(Set(updated.tags.values.flatMap { $0 }), Set(draft.tags))
        return updated
    }

    private struct Fixture { let id: UUID; let namespace: String; let app: XCUIApplication }
    private func launch(challenge: Bool = false) async throws -> Fixture {
        let id = UUID()
        let app = XCUIApplication(bundleIdentifier: "me.alexsyw.e1547")
        let fixture = Fixture(id: id, namespace: "xcui-" + id.uuidString.lowercased(), app: app)
        let initial = try await audit(fixture, phase: "before-launch")
        XCTAssertTrue(initial.isEmpty)
        app.launchArguments = ["--e1547-ui-fixture", "--e1547-ui-session", id.uuidString,
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + (challenge ? [] : ["--e1547-ui-queue"])
        app.launch()
        do {
            let tile = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Post 1[,\u{00a0}\u{202f} ]?000")).firstMatch
            try await tap(tile, "fixture post tile", in: app)
            try await wait("post detail", in: app) { postBar(app).isHittable }
            attachJSON(["fixtureOrigin": origin.absoluteString, "fixtureSession": fixture.namespace,
                "fixtureData": "workflow", "fixtureScenario": challenge ? "challenge-write" : "normal",
                "auditMeaning": "Accepted mutations; rejected challenges are not recorded by /__mutations."], name: "fixture-namespace")
            return fixture
        } catch { app.terminate(); throw error }
    }
    private func openEditor(_ app: XCUIApplication) async throws {
        let actions = app.buttons["Post actions"].firstMatch
        try await reveal(actions, in: app, requireHittable: false)
        // iOS 18 may expose the SwiftUI Menu's visible wrapper as non-hittable.
        actions.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        try await tap(app.buttons["Edit post"].firstMatch, "Edit post action", in: app)
        try await wait("post editor", in: app) { app.navigationBars["Edit post"].isHittable }
    }
    private func saveAndDismiss(_ app: XCUIApplication) async throws {
        try await tap(app.buttons["Save"].firstMatch, "explicit Save", in: app)
        try await wait("saved editor dismisses", in: app) { !app.navigationBars["Edit post"].exists && postBar(app).isHittable }
    }
    private func postBar(_ app: XCUIApplication) -> XCUIElement {
        app.navigationBars.matching(NSPredicate(format: "identifier MATCHES %@", "Post #1[,\u{00a0}\u{202f} ]?000")).firstMatch
    }
    private func input(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        // A vertical SwiftUI TextField can switch its AX type while editing.
        // Re-resolve by stable identity without capturing its previous type.
        app.descendants(matching: .any).matching(NSPredicate(
            format: "(identifier == %@ OR label == %@) AND (elementType == %d OR elementType == %d)",
            identifier, identifier, XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue)).firstMatch
    }
    private func valueMatches(_ field: XCUIElement, _ expected: String) -> Bool {
        guard field.exists else { return false }
        let value = field.value as? String ?? ""
        return value == expected || (expected.isEmpty && value == field.placeholderValue)
    }
    private func replace(_ identifier: String, with value: String, in app: XCUIApplication) async throws {
        try await reveal(input(identifier, in: app), in: app, editable: true, searchUpwards: identifier == "Message text")
        let field = input(identifier, in: app)
        try await stableInput(field, in: app)
        visiblePoint(field, in: app).tap()
        // Focus moves the keyboard and footer; re-evaluate the visible input
        // before selecting text so the gesture cannot hit Save underneath it.
        try await reveal(input(identifier, in: app), in: app, editable: true)
        let current = input(identifier, in: app)
        try await stableInput(current, in: app)
        if identifier == "post.edit.tags", !valueMatches(current, "") {
            // Tags are one paragraph. Native triple-tap selects that paragraph
            // even when the touch callout is not presented by UITextView.
            current.tap(withNumberOfTaps: 3, numberOfTouches: 1)
        } else if !valueMatches(current, "") {
            visiblePoint(current, in: app).press(forDuration: 1)
            let menuDeadline = Date().addingTimeInterval(1)
            while !selectAllAvailable(in: app), Date() < menuDeadline { try await Task.sleep(for: .milliseconds(100)) }
            if identifier != "Message text", !selectAllAvailable(in: app),
               !(identifier == "post.edit.parent" && cutAvailable(in: app)) {
                // The multiline TextField's long-press positions its caret.
                // Tapping that same insertion point opens the native edit menu.
                try await stableInput(current, in: app)
                visiblePoint(current, in: app).tap()
            }
            try await wait("native Select All", in: app) {
                selectAllAvailable(in: app) || (identifier == "post.edit.parent" && cutAvailable(in: app))
            }
            if selectAllAvailable(in: app) {
                let select = app.menuItems["Select All"].firstMatch.isHittable ? app.menuItems["Select All"].firstMatch : app.buttons["Select All"].firstMatch
                try await tap(select, "select existing field text", in: app)
            } else {
                // A numeric parent's single selected word can already be the
                // whole field. Prove that through the real Cut result before
                // entering anything; a partial selection must fail acceptance.
                let cut = app.menuItems["Cut"].firstMatch.isHittable ? app.menuItems["Cut"].firstMatch : app.buttons["Cut"].firstMatch
                try await tap(cut, "cut selected parent value", in: app)
                try await wait("entire parent was selected", in: app) { valueMatches(input(identifier, in: app), "") }
            }
        }
        input(identifier, in: app).typeText(value.isEmpty ? XCUIKeyboardKey.delete.rawValue : value)
        try await wait("exact input " + identifier, in: app) { valueMatches(input(identifier, in: app), value) }
    }
    private func selectAllAvailable(in app: XCUIApplication) -> Bool {
        (app.menuItems["Select All"].firstMatch.exists && app.menuItems["Select All"].firstMatch.isHittable) ||
            (app.buttons["Select All"].firstMatch.exists && app.buttons["Select All"].firstMatch.isHittable)
    }
    private func cutAvailable(in app: XCUIApplication) -> Bool {
        (app.menuItems["Cut"].firstMatch.exists && app.menuItems["Cut"].firstMatch.isHittable) ||
            (app.buttons["Cut"].firstMatch.exists && app.buttons["Cut"].firstMatch.isHittable)
    }
    private func settledEditorAfterVerification(in app: XCUIApplication) async throws {
        var lastGeometry: [CGRect]?
        var stableSince: Date?
        try await wait("settled editor after same-identity recovery", in: app) {
            let reason = input("post.edit.reason", in: app)
            guard !app.navigationBars["Verify access"].exists, !app.webViews.firstMatch.exists,
                  app.navigationBars["Edit post"].isHittable, app.buttons["Save"].firstMatch.isEnabled,
                  reason.exists, let form = editorForm(in: app) else {
                stableSince = nil; return false
            }
            // The navigation bar returns before the keyboard restores focus.
            // Wait for the real Form offset to settle before querying lazy rows.
            let geometry = [form.frame, reason.frame, viewport(app)]
            if geometry != lastGeometry {
                lastGeometry = geometry; stableSince = Date(); return false
            }
            guard let stableSince else { stableSince = Date(); return false }
            return Date().timeIntervalSince(stableSince) >= 0.4
        }
        attach(app, name: "editor-settled-after-verification")
        let form = try XCTUnwrap(editorForm(in: app))
        attachJSON(["reason": String(describing: input("post.edit.reason", in: app).frame),
                    "form": String(describing: form.frame),
                    "viewport": String(describing: viewport(app))],
                   name: "editor-settled-after-verification-geometry")
    }
    private func stableInput(_ field: XCUIElement, in app: XCUIApplication) async throws {
        var lastField: CGRect?
        var lastViewport: CGRect?
        var stableSince: Date?
        let until = Date().addingTimeInterval(20)
        while Date() < until {
            if field.exists {
                let frame = field.frame, viewport = viewport(app)
                if !field.isHittable || !editableFrameIsVisible(frame, in: viewport) {
                    // Focus can change keyboard height and Form offset after
                    // the first reveal. Re-pan the real field into view rather
                    // than waiting forever at its old screen position.
                    stableSince = nil
                    try await reveal(field, in: app, editable: true)
                } else if frame != lastField || viewport != lastViewport {
                    lastField = frame; lastViewport = viewport; stableSince = Date()
                } else if let stableSince, Date().timeIntervalSince(stableSince) >= 0.4 { return }
                else if stableSince == nil { stableSince = Date() }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        attach(app, name: "failure-stable text input viewport")
        XCTFail("Timed out waiting for stable text input viewport")
        throw Failure.timeout
    }
    private func viewport(_ app: XCUIApplication) -> CGRect {
        let editor = app.navigationBars["Edit post"]
        let top = (!app.navigationBars["Preview changes"].exists && editor.exists ? editor.frame.maxY :
            app.navigationBars.allElementsBoundByIndex.filter(\.isHittable).map(\.frame.maxY).max() ?? 100) + 8
        let keyboard = app.keyboards.firstMatch
        var bottom = keyboard.exists && keyboard.isHittable ? keyboard.frame.minY : app.frame.maxY - 34
        let save = app.buttons["Save"].firstMatch
        if save.exists && save.isHittable { bottom = min(bottom, save.frame.minY - 8) }
        return CGRect(x: app.frame.minX, y: top, width: app.frame.width, height: max(0, bottom - top))
    }
    private func visiblePoint(_ element: XCUIElement, in app: XCUIApplication) -> XCUICoordinate {
        let visible = element.frame.intersection(viewport(app))
        if element.identifier == "post.edit.sources" {
            // The observed URL field wraps its second source over two lines.
            // Use the leading text position, not the inter-line center of the
            // whole multiline frame, when positioning and tapping its caret.
            return app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: visible.minX + 6, dy: visible.minY + 11))
        }
        return app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: visible.midX, dy: visible.midY))
    }
    private func editableFrameIsVisible(_ frame: CGRect, in viewport: CGRect) -> Bool {
        guard !frame.isEmpty else { return false }
        return frame.height <= viewport.height ? viewport.contains(frame) : frame.intersection(viewport).height >= 64
    }
    private func editorForm(in app: XCUIApplication) -> XCUIElement? {
        guard app.navigationBars["Edit post"].exists, !app.navigationBars["Preview changes"].exists else { return nil }
        // Resolve from a real field: Form lazily removes offscreen AX children,
        // and the underlying post page owns another CollectionView.
        for identifier in ["post.edit.reason", "post.edit.parent", "post.edit.sources", "post.edit.tags",
                           "post.edit.preview", "post.edit.rating", "Message text"] {
            let form = app.collectionViews.containing(.any, identifier: identifier).firstMatch
            if form.exists { return form }
        }
        return nil
    }
    private func pan(_ form: XCUIElement, towardTop: Bool, in app: XCUIApplication) {
        let area = form.frame.intersection(viewport(app))
        let headers = form.staticTexts.allElementsBoundByIndex.filter {
            ["DESCRIPTION", "TAGS", "SOURCES", "EDIT REASON"].contains($0.label.uppercased()) && $0.isHittable && area.contains($0.frame) &&
                (towardTop ? $0.frame.midY < area.maxY - 60 : $0.frame.midY > area.minY + 60)
        }.sorted { towardTop ? $0.frame.minY < $1.frame.minY : $0.frame.minY > $1.frame.minY }
        let header = headers.first
        let start = CGPoint(x: header?.frame.midX ?? form.frame.minX + 24,
                            y: header?.frame.midY ?? (towardTop ? area.minY + 36 : area.maxY - 36))
        let end = CGPoint(x: start.x, y: towardTop ? min(start.y + 180, area.maxY - 12) : max(start.y - 180, area.minY + 12))
        XCTAssertTrue(form.frame.contains(start)); XCTAssertTrue(area.contains(start)); XCTAssertTrue(area.contains(end))
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: start.x, dy: start.y)).press(forDuration: 0.05,
            thenDragTo: origin.withOffset(CGVector(dx: end.x, dy: end.y)), withVelocity: .slow, thenHoldForDuration: 0.2)
    }
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, editable: Bool = false,
                        requireHittable: Bool = true, searchUpwards: Bool = false) async throws {
        func visible() -> Bool {
            guard element.exists, !element.frame.isEmpty else { return false }
            if editable {
                return element.isHittable && editableFrameIsVisible(element.frame, in: viewport(app))
            }
            return (!requireHittable || element.isHittable) && viewport(app).contains(element.frame)
        }
        for _ in 0..<16 {
            if visible() { return }
            let frame = viewport(app)
            let above = element.exists && !element.frame.isEmpty ? element.frame.minY < frame.minY : searchUpwards
            if let form = editorForm(in: app) {
                pan(form, towardTop: above, in: app)
                continue
            }
            let start = above ? frame.minY + 20 : frame.maxY - 20
            let distance = min(180, frame.height - 40)
            let origin = app.coordinate(withNormalizedOffset: .zero)
            // Non-form post/preview pages retain their ordinary scroll margin.
            origin.withOffset(CGVector(dx: app.frame.minX + 8, dy: start)).press(forDuration: 0.1,
                thenDragTo: origin.withOffset(CGVector(dx: app.frame.minX + 8, dy: start + (above ? distance : -distance))),
                withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        let name = element.exists ? element.identifier : "offscreen control"
        try await wait("visible " + name, in: app, condition: visible)
    }
    private func tap(_ element: XCUIElement, _ name: String, in app: XCUIApplication) async throws {
        var lastFrame: CGRect?
        var stableSince: Date?
        try await wait(name, in: app) {
            guard element.exists && element.isEnabled && element.isHittable else { stableSince = nil; return false }
            let frame = element.frame
            if frame != lastFrame { lastFrame = frame; stableSince = Date(); return false }
            guard let stableSince else { stableSince = Date(); return false }
            return Date().timeIntervalSince(stableSince) >= 0.4
        }
        element.tap()
    }
    private func wait(_ name: String, in app: XCUIApplication, condition: () -> Bool) async throws {
        let until = Date().addingTimeInterval(20)
        while Date() < until {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        attach(app, name: "failure-" + name)
        XCTFail("Timed out waiting for " + name)
        throw Failure.timeout
    }
    private struct Mutation: Codable, Equatable { let method: String; let path: String; let fields: [String: String] }
    private struct Post: Decodable, Equatable {
        struct Relationships: Decodable, Equatable { let parent_id: Int? }
        let id: Int
        let description: String
        let rating: String
        let tags: [String: [String]]
        let sources: [String]
        let relationships: Relationships
        var orderedTags: [String] {
            let order = ["general", "species", "character", "copyright", "artist", "invalid", "lore", "meta"]
            return (order + tags.keys.filter { !order.contains($0) }.sorted()).flatMap { tags[$0] ?? [] }
        }
    }
    private enum Failure: Error { case timeout, unexpectedResponse }
    private func post(_ fixture: Fixture) async throws -> Post {
        // The v2 post endpoint answers GET /posts/{id}.json with the bare post object.
        try JSONDecoder().decode(Post.self, from: await read("/posts/1000.json", fixture: fixture))
    }
    private func audit(_ fixture: Fixture, phase: String) async throws -> [Mutation] {
        let data = try await read("/__mutations", fixture: fixture)
        attachJSON(["fixtureSession": fixture.namespace, "phase": phase,
            "acceptedMutations": try JSONSerialization.jsonObject(with: data)], name: "audit-" + phase)
        return try JSONDecoder().decode([Mutation].self, from: data)
    }
    private func read(_ path: String, fixture: Fixture) async throws -> Data {
        precondition(["/__mutations", "/posts/1000.json"].contains(path))
        var request = URLRequest(url: origin.appending(path: path))
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.setValue(fixture.namespace, forHTTPHeaderField: "X-Fixture-Session")
        request.setValue("workflow", forHTTPHeaderField: "X-Fixture-Data")
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        let client = URLSession(configuration: config, delegate: PostEditingNoRedirects(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let (data, response) = try await client.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.host == "127.0.0.1", response.url?.port == 18087 else { throw Failure.unexpectedResponse }
        return data
    }
    private func finish(_ fixture: Fixture, name: String) {
        attach(fixture.app, name: name)
        fixture.app.terminate()
    }
    private func attach(_ app: XCUIApplication, name: String) {
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
        let tree = XCTAttachment(string: app.debugDescription); tree.name = name + "-tree"; tree.lifetime = .keepAlways; add(tree)
    }
    private func attachJSON(_ value: [String: Any], name: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) else { return }
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}

private final class PostEditingNoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}
#endif
