import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import E1547

final class MarkupEditingTests: XCTestCase {
    func testWrapsUnicodeSelectionAndKeepsSurroundingDraft() {
        let result = DTextEditing.enclose("猫 🎉 end", selection: NSRange(location: 2, length: 2), opening: "[b]", closing: "[/b]")
        XCTAssertEqual(result.text, "猫 [b]🎉[/b] end")
        XCTAssertEqual(result.cursorUTF16, 7)
    }
    func testInsertsLinkAtCaretWithoutDroppingDraft() {
        let result = DTextEditing.enclose("before after", selection: NSRange(location: 7, length: 0), opening: "\"", closing: "\":[https://example.test]", emptyText: "link")
        XCTAssertEqual(result.text, "before \"link\":[https://example.test]after")
        XCTAssertEqual(result.cursorUTF16, 12)
    }
    func testFormattingBoundsStaleRangesAndDoesNotSplitUnicodeCharacters() {
        let missing = DTextEditing.enclose("new", selection: NSRange(location: NSNotFound, length: Int.max), opening: "[b]", closing: "[/b]")
        XCTAssertEqual(missing.text, "new[b][/b]")
        let emoji = DTextEditing.enclose("A🎉e\u{301}Z", selection: NSRange(location: 2, length: 1), opening: "[b]", closing: "[/b]")
        XCTAssertEqual(emoji.text, "A[b]🎉[/b]e\u{301}Z")
        let combining = DTextEditing.enclose("Ae\u{301}Z", selection: NSRange(location: 2, length: 0), opening: "[i]", closing: "[/i]")
        XCTAssertEqual(combining.text, "A[i][/i]e\u{301}Z")
    }
}

@MainActor final class NativeDTextInputTests: XCTestCase {
    func testBindingPublicationCannotEchoAnOlderRenderIntoContinuousInput() {
        var draft = ""
        let state = DTextInputState(), view = UITextView()
        var coordinator: NativeDTextInput.Coordinator?
        let binding = Binding(get: { draft }, set: { value in
            // Reproduce the renderer observing the source during a binding
            // write, before its new value is visible to a subsequent read.
            coordinator?.update(view)
            draft = value
            coordinator?.update(view)
        })
        let editor = NativeDTextInput.Coordinator(text: binding, state: state)
        coordinator = editor
        view.delegate = editor; state.attach(view, owner: editor); editor.update(view)
        let expected = "Document start\n\nInline: [spoiler]\"Profile\":[/users/42] tail[/spoiler]\n猫 🎉 e\u{301}\n"
        for character in expected {
            view.insertText(String(character))
            editor.textViewDidChange(view)
            editor.update(view)
            XCTAssertEqual(view.text, draft)
            XCTAssertEqual(view.selectedRange.location, draft.utf16.count)
        }
        XCTAssertEqual(draft, expected)
        coordinator = nil
    }

    func testSelectionCallbackDoesNotPublishAnIncompleteTextTransaction() {
        var draft = "before", published: [String] = []
        var snapshots: [DTextInputSnapshot] = []
        let state = DTextInputState(), view = UITextView()
        let editor = NativeDTextInput.Coordinator(text: Binding(get: { draft }, set: { draft = $0; published.append($0) }), state: state)
        editor.onSnapshotChanged = { snapshots.append($0) }
        editor.update(view)
        view.text = "before + native edit"
        view.selectedRange = NSRange(location: view.text.utf16.count, length: 0)
        editor.textViewDidChangeSelection(view)
        XCTAssertTrue(published.isEmpty)
        XCTAssertTrue(snapshots.isEmpty, "Autocomplete cannot render a selection from an incomplete text transaction")
        XCTAssertEqual(draft, "before")
        editor.textViewDidChange(view)
        XCTAssertEqual(published, ["before + native edit"])
        XCTAssertEqual(draft, view.text)
        XCTAssertEqual(snapshots, [DTextInputSnapshot(text: draft, selection: NSRange(location: draft.utf16.count, length: 0))])
    }

    func testSelectAllTagReplacementAndCaretCompletionUseTheCurrentUTF16Buffer() {
        var draft = (1...46).map { "tag_\($0)" }.joined(separator: " ")
        var observed: DTextInputSnapshot?
        let state = DTextInputState(), view = UITextView()
        let editor = NativeDTextInput.Coordinator(text: Binding(get: { draft }, set: { draft = $0 }), state: state)
        view.delegate = editor; state.attach(view, owner: editor); editor.update(view)
        editor.onSnapshotChanged = { snapshot in
            observed = snapshot
            // Updating autocomplete can synchronously cause a parent render.
            editor.update(view)
        }
        view.selectedRange = NSRange(location: 0, length: draft.utf16.count)
        editor.textViewDidChangeSelection(view)
        view.insertText("cat dog tail")
        editor.textViewDidChange(view)
        XCTAssertEqual(draft, "cat dog tail")
        XCTAssertEqual(observed?.text, draft)
        XCTAssertEqual(observed?.selection, NSRange(location: 12, length: 0))

        view.selectedRange = NSRange(location: 5, length: 0)
        editor.textViewDidChangeSelection(view)
        let current = state.prepareForFormatting(fallback: draft)
        XCTAssertEqual(current.selection.location, 5)
        XCTAssertEqual(SearchExpression(raw: current.text).activeToken(cursorUTF16: 5).search, "dog")
        let completed = SearchExpression(raw: current.text).completing("doggo", cursorUTF16: NSMaxRange(current.selection))
        state.select(text: completed.text, range: NSRange(location: completed.cursorUTF16, length: 0))
        draft = completed.text
        editor.update(view)
        XCTAssertEqual(view.text, "cat doggo tail")
        XCTAssertEqual(view.selectedRange.location, completed.cursorUTF16)
        editor.onSnapshotChanged = nil
    }

    func testContinuousMultilineUnicodeInputAndSelectionSurviveSwiftUIUpdates() {
        var draft = ""
        let state = DTextInputState(), view = UITextView()
        let coordinator = NativeDTextInput.Coordinator(text: Binding(get: { draft }, set: { draft = $0 }), state: state)
        view.delegate = coordinator
        state.attach(view, owner: coordinator)
        coordinator.update(view)
        let chunks = (0..<40).map { "Line \($0): 猫 🎉 e\u{301}\n" }
        for chunk in chunks {
            view.insertText(chunk)
            coordinator.textViewDidChange(view)
            let nativeRange = view.selectedRange
            coordinator.update(view)
            XCTAssertEqual(view.text, draft)
            XCTAssertEqual(view.selectedRange, nativeRange)
        }
        XCTAssertEqual(draft, chunks.joined())
        view.selectedRange = NSRange(location: 5, length: 3)
        coordinator.textViewDidChangeSelection(view)
        coordinator.update(view)
        XCTAssertEqual(view.selectedRange, NSRange(location: 5, length: 3), "A render must not replace a user's selection with the old caret")
    }

    func testFormattingAndPreviewRecreationKeepExactDraftAndCaret() {
        var draft = "Before 猫 🎉 after"
        let state = DTextInputState(), first = UITextView()
        let binding = Binding(get: { draft }, set: { draft = $0 })
        let coordinator = NativeDTextInput.Coordinator(text: binding, state: state)
        first.delegate = coordinator; state.attach(first, owner: coordinator); coordinator.update(first)
        first.selectedRange = (draft as NSString).range(of: "猫 🎉")
        coordinator.textViewDidChangeSelection(first)
        let current = state.prepareForFormatting(fallback: draft)
        let formatted = DTextEditing.enclose(current.text, selection: current.selection, opening: "[b]", closing: "[/b]")
        state.select(text: formatted.text, range: NSRange(location: formatted.cursorUTF16, length: 0))
        draft = formatted.text
        coordinator.update(first)
        XCTAssertEqual(first.text, "Before [b]猫 🎉[/b] after")
        XCTAssertEqual(first.selectedRange.location, formatted.cursorUTF16)

        let replacement = UITextView()
        let next = NativeDTextInput.Coordinator(text: binding, state: state)
        state.attach(replacement, owner: next)
        NativeDTextInput.dismantleUIView(first, coordinator: coordinator)
        next.update(replacement)
        XCTAssertEqual(replacement.text, draft)
        XCTAssertEqual(replacement.selectedRange, first.selectedRange)
    }

    func testShorterReplacementClampsOldSelectionWithoutPublishingTheOldBuffer() {
        var draft = "An older long draft"
        let state = DTextInputState(), view = UITextView()
        let coordinator = NativeDTextInput.Coordinator(text: Binding(get: { draft }, set: { draft = $0 }), state: state)
        view.delegate = coordinator; state.attach(view, owner: coordinator); coordinator.update(view)
        view.selectedRange = NSRange(location: draft.utf16.count, length: 0)
        coordinator.textViewDidChangeSelection(view)
        draft = "猫"
        coordinator.update(view)
        XCTAssertEqual(view.text, "猫")
        XCTAssertEqual(draft, "猫")
        XCTAssertEqual(view.selectedRange, NSRange(location: 1, length: 0))
    }

    func testMarkedTextSurvivesUpdateAndFormattingUsesTheCommittedComposition() throws {
        var draft = "Before "
        let state = DTextInputState(), view = UITextView()
        let coordinator = NativeDTextInput.Coordinator(text: Binding(get: { draft }, set: { draft = $0 }), state: state)
        view.delegate = coordinator; state.attach(view, owner: coordinator); coordinator.update(view)
        view.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0))
        coordinator.textViewDidChange(view)
        XCTAssertNotNil(view.markedTextRange)
        let composed = try XCTUnwrap(view.text)
        coordinator.update(view)
        XCTAssertEqual(view.text, composed)
        XCTAssertNotNil(view.markedTextRange)
        let current = state.prepareForFormatting(fallback: draft)
        XCTAssertNil(view.markedTextRange)
        XCTAssertEqual(current.text, composed)
        XCTAssertEqual(current.selection.location, composed.utf16.count)
    }
}
