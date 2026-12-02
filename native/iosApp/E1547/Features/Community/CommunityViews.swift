import SwiftUI

struct CommunityComposer: View {
    let title: LocalizedStringKey
    let session: AccountSession
    let submit: (String) async throws -> Void
    let canSubmit: Bool
    @State private var generation: UUID
    private let identity: Identity?
    @State private var bodyText: String
    @State private var saving = false
    @State private var error: NativeAPIError?
    @Environment(\.dismiss) private var dismiss
    init(title: LocalizedStringKey, body: String = "", session: AccountSession, canSubmit: Bool = true, submit: @escaping (String) async throws -> Void) {
        self.title = title; self.session = session; self.submit = submit; self.canSubmit = canSubmit; identity = session.identity
        _generation = State(initialValue: session.generation)
        _bodyText = State(initialValue: body)
    }
    var body: some View {
        NativeRouteStack(session: session) {
            Form {
                NativeDTextEditor(text: $bodyText, session: session)
                if !canSubmit { ProgressView("community.loading") }
                if let error { Text(error.message).foregroundStyle(.red) }
                if error == .challenge { SessionChallengeButton(session: session) }
                if saving { ProgressView("community.sending") }
            }
            .disabled(saving)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("action.cancel") { dismiss() }.disabled(saving) } }
            .flowFooter { FlowActionButton(title: "community.send", action: send).disabled(saving || !canSubmit || session.state != .ready || bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            .interactiveDismissDisabled(saving)
            .onChange(of: session.generation) {
                if session.identity != identity { dismiss() }
                else { generation = session.generation; saving = false; error = nil }
            }
        }
    }
    private func send() {
        guard !saving, canSubmit, generation == session.generation else { return }
        saving = true; error = nil
        let body = bodyText, generation = generation
        Task {
            do {
                try await submit(body)
                guard generation == session.generation else { return }
                dismiss()
            } catch { if generation == session.generation { self.error = error as? NativeAPIError ?? .transport } }
            if generation == session.generation { saving = false }
        }
    }
}

struct CommunityDraft: Identifiable {
    let id = UUID()
    let body: String
    var editingID: Int64?
    let owner: Identity?
    func belongs(to identity: Identity?) -> Bool { owner == identity }
}

struct CommunityHeader: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let author: String
    let authorID: Int64
    let created: String
    let updated: String?
    let hidden: Bool
    let avatar: CommunityAvatarState
    let cache: MediaCacheService?
    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                authorLink
                HStack(alignment: .top) {
                    timestamps(alignment: .leading)
                    Spacer(minLength: 8)
                    hiddenIndicator
                }
            }
        } else {
            HStack(alignment: .top) {
                authorLink
                Spacer(minLength: 8)
                timestamps(alignment: .trailing)
                hiddenIndicator
            }
        }
    }
    private var authorLink: some View {
        NavigationLink(value: AppRoute.profile(String(authorID))) {
            Label { Text(author) } icon: { CommunityAvatar(name: author, state: avatar, cache: cache) }
        }
    }
    private func timestamps(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment) {
            Text(NativeTimestamp.compact(created)).font(.caption).foregroundStyle(.secondary)
                .accessibilityLabel(NativeTimestamp.display(created))
            if let updated, updated != created {
                Text("community.edited \(NativeTimestamp.compact(updated))").font(.caption2).foregroundStyle(.secondary)
                    .accessibilityLabel(Text("community.edited \(NativeTimestamp.display(updated))"))
            }
        }
    }
    @ViewBuilder private var hiddenIndicator: some View {
        if hidden {
            Image(systemName: "eye.slash").foregroundStyle(.secondary).accessibilityLabel("community.hidden")
        }
    }
}
struct CommunityWarning: View {
    let warning: String?
    var body: some View {
        if let warning {
            Label(LocalizedStringKey(["warning", "record", "ban"].contains(warning) ? "community.warning." + warning : "community.warning.other"), systemImage: "exclamationmark.triangle")
                .font(.footnote).foregroundStyle(.orange)
        }
    }
}
struct CommunityListStatus<Item: Identifiable & Sendable>: View where Item.ID == Int64 {
    let model: CommunityListModel<Item>
    var body: some View {
        if let error = model.operationError {
            HStack { Text(error.message).foregroundStyle(.red); Spacer(); Button("action.dismiss", systemImage: "xmark") { model.clearOperationError() }.labelStyle(.iconOnly) }
        }
        if let error = model.error {
            Text(error.message).foregroundStyle(.secondary)
            Button("action.retry") { model.loadMore() }
        } else if model.loading {
            ProgressView("community.loading").frame(maxWidth: .infinity)
        } else if model.hasMore {
            ProgressView("community.loading").frame(maxWidth: .infinity).onAppear { model.loadMore() }
        } else if model.visible.isEmpty, !model.loading { Text("community.empty").foregroundStyle(.secondary) }
    }
}

struct SessionChallengeButton: View {
    let session: AccountSession
    var onPresent: () -> Void = {}
    var onDismiss: () -> Void = {}
    @State private var showing = false
    var body: some View {
        Button("challenge.open") { session.requireChallenge(); onPresent(); showing = true }
            .sheet(isPresented: $showing, onDismiss: onDismiss) {
                if let identity = session.identity { ChallengeView(identity: identity, session: session) }
            }
    }
}
