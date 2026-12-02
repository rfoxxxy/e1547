import SwiftUI

struct PostEditorView: View {
    let session: AccountSession
    @State private var identityGeneration: UUID
    private let identity: Identity?
    @Environment(\.dismiss) private var dismiss
    @State private var edit: PostEdit
    @State private var tags: String
    @State private var sources: String
    @State private var parent: String
    @State private var saving = false
    @State private var error: NativeAPIError?
    @State private var preview = false
    @State private var parentError = false
    @State private var parentCheck: Task<Void, Never>?
    private enum EditorField: Hashable { case parent, sources, reason }
    @FocusState private var focusedField: EditorField?
    /// The field being edited when Save was tapped. The Form is disabled while
    /// saving, which clears focus but leaves that field's keyboard up.
    @State private var resumeFocus: EditorField?
    @State private var challengeFocus: EditorField?

    init(post: Post, session: AccountSession) {
        self.session = session; identity = session.identity
        _identityGeneration = State(initialValue: session.generation)
        let edit = PostEdit(post: post)
        _edit = State(initialValue: edit)
        _tags = State(initialValue: edit.tags.joined(separator: " "))
        _sources = State(initialValue: edit.sources.joined(separator: "\n"))
        _parent = State(initialValue: edit.parentID.map(String.init) ?? "")
    }
    private var validParent: Bool { parent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || Int64(parent.trimmingCharacters(in: .whitespacesAndNewlines)).map { $0 > 0 && $0 != edit.original.id } == true }
    private var draft: PostEdit {
        var value = edit
        value.tags = tags.split(whereSeparator: \.isWhitespace).map(String.init)
        value.sources = sources.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        value.parentID = Int64(parent.trimmingCharacters(in: .whitespacesAndNewlines))
        return value
    }
    var body: some View {
        NativeRouteStack(session: session) {
            editorLayout
            .navigationTitle("post.edit").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("action.cancel") { dismiss() }.disabled(saving) } }
            .interactiveDismissDisabled(saving)
            .sheet(isPresented: $preview) { previewContent }
            .onChange(of: session.generation) {
                parentCheck?.cancel()
                if session.identity != identity { dismiss() }
                else { identityGeneration = session.generation; saving = false; error = nil }
            }
            .onChange(of: parent) { parentCheck?.cancel(); parentError = false }
            .onChange(of: focusedField) { old, new in if old == .parent, new != .parent { validateParent() } }
            .onDisappear { parentCheck?.cancel() }
        }
    }
    private var fields: some View {
        Form {
            Section("post.description") { NativeDTextEditor(text: $edit.description, session: session) }
            Section("post.tags") { PostTagsEditorView(tags: $tags, session: session) }
            Section {
                Picker("post.rating", selection: $edit.rating) {
                    Text("rating.s").tag("s"); Text("rating.q").tag("q"); Text("rating.e").tag("e")
                }
                .accessibilityIdentifier("post.edit.rating")
                TextField("post.edit.parent", text: $parent).keyboardType(.numbersAndPunctuation).focused($focusedField, equals: .parent)
                    .accessibilityIdentifier("post.edit.parent")
                if !validParent || parentError { Text("post.edit.parentInvalid").foregroundStyle(.red) }
            }
            Section("post.sources") {
                TextField("post.sources", text: $sources, axis: .vertical).lineLimit(3...10)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .focused($focusedField, equals: .sources)
                    .accessibilityIdentifier("post.edit.sources")
            }
            Section("post.edit.reason") {
                TextField("post.edit.reason", text: $edit.reason, axis: .vertical)
                    .focused($focusedField, equals: .reason)
                    .accessibilityIdentifier("post.edit.reason")
            }
            Section {
                Button("post.edit.preview", systemImage: "eye") { preview = true }
                    .accessibilityIdentifier("post.edit.preview")
                if let error { Text(error.message).foregroundStyle(.red) }
                if error == .challenge {
                    // Verification returns to the field being edited. When UIKit restored
                    // its keyboard by itself, the field could stay under the Save footer;
                    // focusing it anew scrolls it clear, as a tap does.
                    SessionChallengeButton(session: session,
                        onPresent: {
                            challengeFocus = focusedField ?? resumeFocus
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        },
                        onDismiss: { focusedField = challengeFocus; challengeFocus = nil })
                }
                if saving { ProgressView("post.edit.saving") }
            }
        }
        .disabled(saving)
        .safeAreaPadding(.bottom)
    }
    private var saveAction: some View {
        FlowActionButton(title: "action.save", action: save)
            .disabled(saving || !validParent || session.state != .ready)
    }
    @ViewBuilder private var editorLayout: some View {
        if #available(iOS 26.0, *) {
            fields.flowFooter { saveAction }
        } else {
            // Keep the legacy Form bounded above the footer when keyboard types
            // change, with native content spacing at that bottom boundary.
            VStack(spacing: 0) {
                fields
                FlowFooter { saveAction }
            }
            .background(Color(uiColor: .systemGroupedBackground))
        }
    }
    private var previewContent: some View {
        NativeRouteStack(session: session) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    NativeDTextContent(text: draft.description, session: session)
                    LabeledContent("post.rating", value: draft.rating.uppercased())
                    Text(draft.tags.joined(separator: " ")).textSelection(.enabled)
                    ForEach(draft.sources, id: \.self) { Text($0).textSelection(.enabled) }
                    if let parentID = draft.parentID { Text("post.parent \(parentID)") }
                }.padding()
            }
            .navigationTitle("post.edit.preview")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("action.done") { preview = false } } }
        }
    }
    private func validateParent() {
        parentCheck?.cancel()
        guard validParent, let parentID = Int64(parent.trimmingCharacters(in: .whitespacesAndNewlines)),
              let api = session.api else { return }
        let generation = session.generation
        parentCheck = Task {
            do { _ = try await api.post(id: parentID) }
            catch { if !Task.isCancelled, session.generation == generation { parentError = true } }
        }
    }
    private func save() {
        guard !saving, validParent, session.generation == identityGeneration, session.state == .ready,
              let api = session.api else { return }
        let draft = draft, identityGeneration = identityGeneration
        if draft.fields.isEmpty { dismiss(); return }
        resumeFocus = focusedField; saving = true; error = nil
        Task {
            let succeeded = await api.postMutations.save(draft, api: api)
            guard identityGeneration == session.generation else { return }
            saving = false
            if succeeded { dismiss() }
            else { error = api.postMutations.errors[draft.original.id] ?? .transport }
        }
    }
}
