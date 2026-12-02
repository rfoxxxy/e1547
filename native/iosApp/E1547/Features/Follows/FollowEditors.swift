import SwiftUI

struct FollowEditorView: View {
    let session: AccountSession
    let value: SavedExpression?
    private let owner: Identity?
    @State private var expression: String
    @State private var title: String
    @State private var kind: SavedExpression.Kind
    @State private var error: NativeAPIError?
    @Environment(\.dismiss) private var dismiss
    init(session: AccountSession, value: SavedExpression? = nil, initialKind: SavedExpression.Kind) {
        self.session = session; self.value = value; owner = session.identity
        _expression = State(initialValue: value?.expression ?? "")
        _title = State(initialValue: value?.title ?? "")
        _kind = State(initialValue: value?.kind ?? initialKind)
    }
    var body: some View {
        NavigationStack {
            Form {
                TextField("follow.expression", text: $expression, axis: .vertical).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("follow.titleFilter", text: $title)
                Picker("follow.type", selection: $kind) { ForEach(SavedExpression.Kind.allCases, id: \.rawValue) { Text($0.title).tag($0) } }
                Text("follow.expressionHelp").font(.footnote).foregroundStyle(.secondary)
                if let error { Text(error.message).foregroundStyle(.red) }
            }
            .navigationTitle(LocalizedStringKey(value == nil ? "follow.add" : "follow.edit"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("action.cancel") { dismiss() } } }
            .flowFooter { FlowActionButton(title: "action.save", action: save).disabled(expression.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            .onChange(of: session.identity) { if owner != session.identity { dismiss() } }
        }
    }
    private func save() {
        guard let owner, owner == session.identity else { return }
        do {
            let activity = session.identityStore.activity
            if let value { try activity.follows.update(id: value.id, identityID: owner.id, expression: expression, title: title, kind: kind) }
            else { try activity.follows.add(expression, title: title, kind: kind, identityID: owner.id) }
            activity.changed(); session.reloadLocalState(); activity.start(owner)
            if kind == .notify { Task { await FollowNotifications.shared.requestPermission(store: session.identityStore, identityID: owner.id) } }
            dismiss()
        } catch { self.error = error as? NativeAPIError ?? .storage }
    }
}

struct FollowMultilineEditor: View {
    let session: AccountSession
    private let owner: Identity?
    @State private var texts: [SavedExpression.Kind: String] = [:]
    @State private var error: NativeAPIError?
    @State private var loaded = false
    @Environment(\.dismiss) private var dismiss
    init(session: AccountSession) { self.session = session; owner = session.identity }
    var body: some View {
        NavigationStack {
            Form {
                Section { Text("follow.multilineHelp").font(.footnote).foregroundStyle(.secondary) }
                ForEach(SavedExpression.Kind.allCases, id: \.rawValue) { kind in
                    Section { TextEditor(text: Binding(get: { texts[kind] ?? "" }, set: { texts[kind] = $0 })).frame(minHeight: 140).textInputAutocapitalization(.never).autocorrectionDisabled() } header: { Text(kind.title) }
                }
                if let error { Text(error.message).foregroundStyle(.red) }
            }
            .navigationTitle("follow.editAll")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("action.cancel") { dismiss() } } }
            .flowFooter { FlowActionButton(title: "action.save", action: save).disabled(!loaded) }
            .task {
                guard !loaded, let owner else { return }
                do {
                    let rows = try session.identityStore.savedExpressions(for: owner.id)
                    for kind in SavedExpression.Kind.allCases { texts[kind] = rows.filter { $0.kind == kind }.map(\.expression).joined(separator: "\n") }
                    loaded = true
                } catch { self.error = .storage }
            }
            .onChange(of: session.identity) { if owner != session.identity { dismiss() } }
        }
    }
    private func save() {
        guard let owner, owner == session.identity else { return }
        do {
            let activity = session.identityStore.activity
            try activity.follows.replaceGroups(texts, identityID: owner.id)
            activity.changed(); session.reloadLocalState(); activity.start(owner)
            if !(texts[.notify] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { Task { await FollowNotifications.shared.requestPermission(store: session.identityStore, identityID: owner.id) } }
            dismiss()
        } catch { self.error = error as? NativeAPIError ?? .storage }
    }
}
