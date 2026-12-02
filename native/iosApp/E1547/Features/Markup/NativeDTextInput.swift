import Observation
import SwiftUI
import UIKit

struct DTextInputSnapshot: Equatable {
    let text: String
    let selection: NSRange
}

/// UIKit owns live editing. Stored selections are UTF-16 offsets paired with
/// their source text, never String.Index values from an earlier draft.
@MainActor @Observable final class DTextInputState {
    // A live selection is imperative editor state, not a render trigger. In
    // particular it must not render an older Binding halfway through typing.
    @ObservationIgnored private(set) var snapshot: DTextInputSnapshot?
    private(set) var selectionRevision = 0
    @ObservationIgnored private weak var view: UITextView?
    @ObservationIgnored private weak var owner: AnyObject?

    func attach(_ view: UITextView, owner: AnyObject) { self.view = view; self.owner = owner }
    func detach(owner: AnyObject) {
        guard self.owner === owner else { return }
        view = nil; self.owner = nil
    }
    func record(text: String, range: NSRange) {
        snapshot = DTextInputSnapshot(text: text, selection: DTextEditing.boundedSelection(range, in: text))
    }
    func select(text: String, range: NSRange) {
        record(text: text, range: range)
        selectionRevision += 1
    }
    func prepareForFormatting(fallback: String) -> DTextInputSnapshot {
        if let view {
            // Complete an input-method composition before applying formatting.
            // Its delegate publishes the committed text to the owning draft.
            view.unmarkText()
            let text = view.text ?? ""
            return DTextInputSnapshot(text: text, selection: DTextEditing.formattingSelection(view.selectedRange, in: text))
        }
        if let snapshot, snapshot.text == fallback { return snapshot }
        return DTextInputSnapshot(text: fallback, selection: NSRange(location: fallback.utf16.count, length: 0))
    }
}

struct NativeDTextInput: UIViewRepresentable {
    @Binding var text: String
    let state: DTextInputState
    var accessibilityLabel = String(localized: "markup.draft", table: "Markup")
    var accessibilityIdentifier: String?
    var lineLimits: ClosedRange<Int>?
    var capitalization: UITextAutocapitalizationType?
    var correction: UITextAutocorrectionType?
    var onEditingChanged: ((Bool) -> Void)?
    var onSnapshotChanged: ((DTextInputSnapshot) -> Void)?
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(text: $text, state: state) }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.textColor = .label
        view.isScrollEnabled = true
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.accessibilityLabel = accessibilityLabel
        view.accessibilityIdentifier = accessibilityIdentifier
        if let capitalization { view.autocapitalizationType = capitalization }
        if let correction { view.autocorrectionType = correction }
        view.delegate = context.coordinator
        state.attach(view, owner: context.coordinator)
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.text = $text
        context.coordinator.onEditingChanged = onEditingChanged
        context.coordinator.onSnapshotChanged = onSnapshotChanged
        state.attach(view, owner: context.coordinator)
        context.coordinator.update(view, isEnabled: isEnabled)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        if let lineLimits {
            let lineHeight = uiView.font?.lineHeight ?? UIFont.preferredFont(forTextStyle: .body).lineHeight
            let inset = uiView.textContainerInset.top + uiView.textContainerInset.bottom
            let measured = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            return CGSize(width: width, height: min(max(measured, lineHeight * CGFloat(lineLimits.lowerBound) + inset),
                                                   lineHeight * CGFloat(lineLimits.upperBound) + inset))
        }
        let height = proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? 180
        return CGSize(width: width, height: max(180, height))
    }
    static func dismantleUIView(_ view: UITextView, coordinator: Coordinator) {
        view.delegate = nil
        coordinator.state.detach(owner: coordinator)
    }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        let state: DTextInputState
        var onEditingChanged: ((Bool) -> Void)?
        var onSnapshotChanged: ((DTextInputSnapshot) -> Void)?
        private var applying = false
        private var publishing = false
        private var appliedSelectionRevision = -1

        init(text: Binding<String>, state: DTextInputState) { self.text = text; self.state = state }

        func update(_ view: UITextView, isEnabled: Bool = true) {
            guard !publishing else { return }
            applying = true
            defer { applying = false }
            if view.isEditable != isEnabled { view.isEditable = isEnabled }
            if view.isSelectable != isEnabled { view.isSelectable = isEnabled }
            // Re-rendering during marked text must not replace the buffer or
            // selection owned by the keyboard's input method.
            guard view.markedTextRange == nil else { return }
            let value = text.wrappedValue
            let replacingText = view.text != value
            let selecting = appliedSelectionRevision != state.selectionRevision
            guard replacingText || selecting else { return }
            let range: NSRange
            if let snapshot = state.snapshot, snapshot.text == value {
                range = DTextEditing.boundedSelection(snapshot.selection, in: value)
            } else if appliedSelectionRevision < 0 {
                range = NSRange(location: value.utf16.count, length: 0)
            } else {
                range = DTextEditing.boundedSelection(view.selectedRange, in: value)
            }
            if replacingText { view.text = value }
            view.selectedRange = range
            appliedSelectionRevision = state.selectionRevision
        }

        func publish(_ view: UITextView) {
            guard !applying, !publishing else { return }
            publishing = true
            defer { publishing = false }
            let value = view.text ?? ""
            state.record(text: value, range: view.selectedRange)
            if text.wrappedValue != value { text.wrappedValue = value }
            notifySnapshot(view)
        }
        private func notifySnapshot(_ view: UITextView) {
            guard view.markedTextRange == nil, let snapshot = state.snapshot,
                  snapshot.text == text.wrappedValue else { return }
            // Selection can precede didChange. Notify autocomplete only after
            // its text agrees with the committed draft, keeping P13's fence.
            let wasPublishing = publishing
            publishing = true
            defer { publishing = wasPublishing }
            onSnapshotChanged?(snapshot)
        }
        func textViewDidBeginEditing(_ textView: UITextView) {
            onEditingChanged?(true)
            state.record(text: textView.text ?? "", range: textView.selectedRange)
            notifySnapshot(textView)
        }
        func textViewDidChange(_ textView: UITextView) { publish(textView) }
        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !applying, !publishing else { return }
            // UIKit can move the selection before its text-change transaction
            // finishes. Only didChange publishes text to the owning draft.
            state.record(text: textView.text ?? "", range: textView.selectedRange)
            notifySnapshot(textView)
        }
        func textViewDidEndEditing(_ textView: UITextView) {
            publish(textView)
            onEditingChanged?(false)
        }
    }
}
