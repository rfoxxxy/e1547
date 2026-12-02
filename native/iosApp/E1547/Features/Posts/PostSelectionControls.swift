import SwiftUI

struct PostSelectionBadge: View {
    let selected: Bool
    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.title2.weight(.semibold))
            .foregroundStyle(selected ? Color.accentColor : .primary)
            .background(.regularMaterial, in: .circle)
            .padding(8)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

private struct PostSelectionControls: ViewModifier {
    @Binding var selection: PostSelection
    let posts: [Post]
    let session: AccountSession
    let favorite: ([Post], Bool, Bool) async throws -> Void
    let download: ([Post]) async throws -> Void
    let errorMessage: (Error) -> LocalizedStringKey
    @State private var working = false
    @State private var failed = false
    @State private var failure: LocalizedStringKey = "error.storage"
    @AppStorage("posts.upvoteFavorites") private var upvoteFavorites = false

    private var selected: [Post] { selection.posts(from: posts) }
    private var links: [URL] {
        guard let base = session.identity.flatMap({ URL(string: $0.host) }) else { return [] }
        return selected.map { base.appending(path: "posts/\($0.id)") }
    }
    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(selection.isActive)
            .toolbar {
                if selection.isActive {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("action.cancel") { selection.clear() }.disabled(working)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(LocalizedStringKey(selection.allSelected(in: posts) ? "posts.selection.none" : "posts.selection.all")) { selection.toggleAll(posts) }
                            .disabled(working || posts.isEmpty)
                    }
                }
            }
            // Keep this wrapper mounted: entering selection must not recreate
            // the scroll view or move the user's current position.
            .localSelectionBar(visible: selection.isActive) {
                HStack(spacing: 12) {
                    Text("posts.selection.count \(selected.count)")
                        .font(.subheadline.monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if working { ProgressView() }
                    actionButtons
                }
            }
            .onChange(of: posts.map(\.id)) { selection.retainVisible(posts) }
            .onChange(of: session.generation) { selection.clear(); working = false; failed = false }
            .alert("posts.selection.failed", isPresented: $failed) {
                Button("action.ok", role: .cancel) {}
            } message: { Text(failure) }
    }
    @ViewBuilder private var actionButtons: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 12) { actions.buttonStyle(.glass) }
        } else { actions.buttonStyle(.bordered) }
    }
    private var actions: some View {
        HStack(spacing: 12) {
            if session.identity?.username != nil {
                let batch = selection.favoriteBatch(from: posts)
                Button {
                    let upvote = upvoteFavorites
                    perform { try await favorite(batch.posts, batch.remove, upvote) }
                } label: {
                    Label(LocalizedStringKey(batch.remove ? "post.favorite.remove" : "post.favorite.add"),
                          systemImage: batch.remove ? "heart.slash" : "heart")
                        .frame(minWidth: 24, minHeight: 24)
                }
            }
            Button {
                let captured = selected
                perform { try await download(captured) }
            } label: {
                Label("media.download.original", systemImage: "square.and.arrow.down")
                    .frame(minWidth: 24, minHeight: 24)
            }
            Menu {
                ShareLink(items: links) { Label("action.share", systemImage: "square.and.arrow.up") }
                Button("post.copyLink", systemImage: "link") { UIPasteboard.general.string = links.map(\.absoluteString).joined(separator: "\n") }
            } label: {
                Label("action.share", systemImage: "square.and.arrow.up")
                    .frame(minWidth: 24, minHeight: 24)
            }
        }
        .labelStyle(.iconOnly)
        .controlSize(.large)
        .buttonBorderShape(.circle)
        .disabled(working || selected.isEmpty || session.state != .ready)
    }
    private func perform(_ operation: @escaping () async throws -> Void) {
        guard !working, !selected.isEmpty, session.state == .ready else { return }
        let generation = session.generation
        working = true
        Task {
            do {
                try await operation()
                guard generation == session.generation else { return }
                selection.clear()
            } catch {
                guard generation == session.generation else { return }
                failure = errorMessage(error); failed = true
            }
            if generation == session.generation { working = false }
        }
    }
}

extension View {
    func postSelectionControls(selection: Binding<PostSelection>, posts: [Post], session: AccountSession,
                               favorite: @escaping ([Post], Bool, Bool) async throws -> Void,
                               download: @escaping ([Post]) async throws -> Void,
                               errorMessage: @escaping (Error) -> LocalizedStringKey) -> some View {
        modifier(PostSelectionControls(selection: selection, posts: posts, session: session,
                                       favorite: favorite, download: download, errorMessage: errorMessage))
    }

    func queuedPostSelection(selection: Binding<PostSelection>, posts: [Post], session: AccountSession) -> some View {
        // Capture the initiating owner in this render. A permission prompt or
        // task suspension must never replace it with a newly active account.
        let owner = session.identity
        let store = session.identityStore
        return postSelectionControls(selection: selection, posts: posts, session: session, favorite: { posts, remove, upvote in
            guard let owner else { throw NativeAPIError.authentication }
            _ = try await store.tasks.enqueue(posts: posts, action: remove ? .unfavorite : .favorite, identity: owner, upvote: upvote)
        }, download: { posts in
            guard let owner else { throw NativeAPIError.authentication }
            _ = try await store.tasks.enqueue(posts: posts, action: .download, identity: owner)
        }, errorMessage: NativeTaskQueue.errorMessage)
    }
}
