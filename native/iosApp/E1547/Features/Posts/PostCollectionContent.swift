import SwiftUI

/// Favorites and pools share post policy, tiles, paging and the existing viewer.
/// Presentation identity is independent of the viewer's selected gallery item.
struct PostCollectionContent: View {
    @Bindable var model: PostsModel
    let session: AccountSession
    let cache: MediaCacheService
    var comic = false
    var tileWidth = 140.0
    var searchViewport: NativePostSearchViewport? = nil
    /// The reference notes refreshes of post search results, not of timelines or profiles.
    var refreshNotes = false
    @State private var refreshNote: PostRefreshNote?
    @Namespace private var zoomNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.nativeContentNavigation) private var navigation
    @Environment(\.postQueryEditing) private var queryEditing
    @State private var exporter = OriginalExportCoordinator()
    @State private var selection = PostSelection()
    @AppStorage("posts.showInfo") private var showInfo = true
    var body: some View {
        ScrollView {
            LazyVStack(spacing: comic ? 8 : 3) {
                if let refreshNote { PostRefreshNoteRow(note: refreshNote) }
                if comic {
                    ForEach(model.visiblePosts) { tile($0, square: false) }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 3)], spacing: 3) {
                        ForEach(model.visiblePosts) { tile($0, square: true) }
                    }
                }
                if model.isLoading, !model.posts.isEmpty { ProgressView("posts.loading").frame(maxWidth: .infinity).padding() }
                if let error = model.error {
                    Text(error.message).foregroundStyle(.secondary).padding()
                    Button("action.retry") { model.loadMore() }
                } else if model.hasMore, !model.posts.isEmpty, !model.isLoading {
                    ProgressView().padding().onAppear { model.loadMore() }
                } else if !model.isLoading, model.visiblePosts.isEmpty {
                    ContentUnavailableView("posts.empty", systemImage: "photo.on.rectangle",
                        description: Text(LocalizedStringKey(model.blockedCount > 0 ? "posts.allHidden" : "posts.empty.help")))
                }
            }.padding(.horizontal, comic ? 0 : 3)
        }
        .overlay {
            if model.posts.isEmpty, model.isLoading {
                ProgressView("posts.loading").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .nativePostSearchViewport(searchViewport)
        .refreshable {
            refreshNote = nil
            let note = await model.refresh()
            if refreshNotes { withAnimation(reduceMotion ? nil : .default) { refreshNote = note } }
        }
        .postRefreshNoteLifetime($refreshNote, reduceMotion: reduceMotion)
        .onChange(of: model.query) { refreshNote = nil }
        .onAppear { model.setPageSize(session.preferences.pageSize) }
        .onChange(of: session.preferences.pageSize) { model.setPageSize(session.preferences.pageSize) }
        .originalExportPresentation(exporter, identityGeneration: session.generation)
        .postOperationFeedback(session: session, exporter: exporter)
        .queuedPostSelection(selection: $selection, posts: model.visiblePosts, session: session)
        .onChange(of: model.revision) { selection.clear() }
        .onChange(of: model.error) { if model.error == .challenge { session.requireChallenge() } }
    }
    private func tile(_ post: Post, square: Bool) -> some View {
        Button {
            if selection.isActive { selection.toggle(post.id) }
            else { open(post) }
        } label: {
            Group {
                if comic { ComicPostImage(post: post, cache: cache, blocked: model.isBlocked(post), fileState: .of(post, session: session)) }
                else { PostTile(post: post, cache: cache, blocked: model.isBlocked(post), fileState: .of(post, session: session), square: square, showInfo: showInfo) }
            }.overlay(alignment: .topTrailing) {
                if selection.isActive { PostSelectionBadge(selected: selection.ids.contains(post.id)) }
            }
        }.buttonStyle(.plain)
            .postZoomSource(namespace: zoomNamespace, id: post.id)
            .accessibilityAddTraits(selection.ids.contains(post.id) ? .isSelected : [])
            .contextMenu {
                PostContextMenu(post: post, session: session, blocked: model.isBlocked(post), exportDisabled: exporter.downloading || exporter.exported != nil,
                                isSelected: selection.ids.contains(post.id), select: { selection.toggle(post.id) }, open: { open(post) }) {
                    guard model.sessionID == session.generation, !model.isBlocked(post), !post.isDeleted else { return }
                    exporter.start(post: post, context: cache.requestContext)
                }
            } preview: { PostContextPreview(post: post, cache: cache, blocked: model.isBlocked(post), fileState: .of(post, session: session)) }
    }
    private func open(_ post: Post) {
        guard model.sessionID == session.generation, session.state == .ready else { return }
        model.selectedID = post.id
        navigation.open(.gallery(PostGalleryRoute(initialPostID: post.id, model: model, queryEditing: queryEditing, zoomNamespace: zoomNamespace)))
    }
}

struct SessionReadinessView: View {
    let session: AccountSession
    @State private var challenge = false
    var body: some View {
        AccountStatusView(session: session) { challenge = true }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .sheet(isPresented: $challenge) {
                if let identity = session.identity { ChallengeView(identity: identity, session: session) }
            }
    }
}

private struct ComicPostImage: View {
    let post: Post
    let cache: MediaCacheService
    let blocked: Bool
    let fileState: PostFileState?
    private var source: URL? { post.isVideo ? (post.sampleURL ?? post.previewURL) : (post.fileURL ?? post.sampleURL ?? post.previewURL) }
    var body: some View {
        Rectangle().fill(.secondary.opacity(0.08))
            .aspectRatio(post.width > 0 && post.height > 0 ? CGFloat(post.width) / CGFloat(post.height) : 1, contentMode: .fit)
            .overlay {
                if blocked { Image(systemName: "eye.slash") }
                else if let fileState { Image(systemName: fileState.symbol) }
                else if let source { cache.image(source).resizable().cancelOnDisappear(true).aspectRatio(contentMode: .fit) }
                else { Image(systemName: PostFileState.unavailable.symbol) }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("post.accessibility \(post.id)"))
            .accessibilityValue(blocked ? Text("post.hidden") : (fileState?.label).map { Text($0) } ?? Text(verbatim: ""))
    }
}
