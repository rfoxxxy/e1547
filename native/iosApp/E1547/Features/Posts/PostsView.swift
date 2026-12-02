import SwiftUI
import Kingfisher

struct PostsView: View {
    let store: IdentityStore
    let session: AccountSession
    var initialQuery = ""
    var title: LocalizedStringKey = "tab.browse"
    var compactHeader = false
    var isActive = true
    var embeddedFeed = false
    var persistsHomeQuery = false
    var sharedSearchViewport: NativePostSearchViewport? = nil
    @State private var model: PostsModel?
    @Environment(\.nativeContentNavigation) private var navigation
    @State private var originalExport = OriginalExportCoordinator()
    @State private var selection = PostSelection()
    @State private var configuredIdentity: UUID?
    @State private var search = ""
    @State private var homeQuerySaveFailed = false
    @State private var searchViewport = NativePostSearchViewport()
    @State private var refreshNote: PostRefreshNote?
    @Namespace private var zoomNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @NativePreferenceStorage("appearance.theme") private var themeValue = AppTheme.system.rawValue
    @State private var blacklist = false
    @State private var challenge = false
    @NativePreferenceStorage("posts.layout") private var layout = "grid"
    @NativePreferenceStorage("posts.tileWidth") private var tileWidth = 140.0
    @NativePreferenceStorage("posts.showInfo") private var showInfo = true
    private var effectiveViewport: NativePostSearchViewport { sharedSearchViewport ?? searchViewport }
    private var queryEditing: PostQueryEditing {
        PostQueryEditing(current: { search }, apply: commitSearch)
    }

    var body: some View {
        titledSurface
        .modifier(NativePostSearch(text: $search, session: session, model: model, tileWidth: $tileWidth,
                                  theme: AppTheme(rawValue: themeValue) ?? .system,
                                  viewport: effectiveViewport, isActive: isActive, persistentBar: embeddedFeed,
                                  onSubmit: commitSearch))
        .environment(\.postQueryEditing, queryEditing)
        .alert("error.storage", isPresented: $homeQuerySaveFailed) { Button("action.ok", role: .cancel) {} }
        .toolbar {
            if isActive {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Picker("posts.layout", selection: $layout) {
                            Text("posts.layout.grid").tag("grid")
                            Text("posts.layout.masonry").tag("masonry")
                            Text("posts.layout.comic").tag("comic")
                            Text("posts.layout.timeline").tag("timeline")
                        }
                        Toggle("posts.showInfo", isOn: $showInfo)
                        Button("posts.selection.select", systemImage: "checkmark.circle") { selection.begin() }
                            .disabled(model?.visiblePosts.isEmpty != false)
                        Button("blacklist.temporary", systemImage: "eye.slash") { blacklist = true }
                    } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("posts.options") }
                }
            }
        }
        .sheet(isPresented: $blacklist) { if let model { TemporaryBlacklistView(model: model) } }
        .sheet(isPresented: $challenge) { if let identity = store.active { ChallengeView(identity: identity, session: session) } }
        .originalExportPresentation(originalExport, identityGeneration: session.generation)
        .postOperationFeedback(session: session, exporter: originalExport)
        .queuedPostSelection(selection: $selection, posts: model?.visiblePosts ?? [], session: session)
        .task { configure() }
        .onAppear { model?.setPageSize(session.preferences.pageSize) }
        .onChange(of: session.preferences.pageSize) { model?.setPageSize(session.preferences.pageSize) }
        .onChange(of: session.state) { configure() }
        .onChange(of: session.preferences.blacklist) { model?.updateBlacklist(session.preferences.blacklist) }
        .onChange(of: session.generation) { model?.cancel(); model = nil; configure() }
        .onChange(of: model?.revision) { selection.clear() }
        .onChange(of: isActive) { if !isActive { selection.clear() } }
        .preference(key: BrowseSelectionActiveKey.self, value: isActive && selection.isActive)
    }

    @ViewBuilder private var titledSurface: some View {
        if embeddedFeed { postsSurface }
        else { postsSurface.navigationTitle(navigationTitle).navigationBarTitleDisplayMode(compactHeader ? .inline : .large) }
    }
    /// A search for one uploader is titled as their uploads, following the committed query.
    private var navigationTitle: Text {
        SearchTitle.of(model?.query ?? search, username: session.identity?.username)?.text ?? Text(title)
    }

    private var postsSurface: some View {
        Group {
            if let model, model.sessionID == session.generation, session.state == .ready, let cache = session.mediaCache {
                postsContent(model, cache: cache)
                    .postVisitTracking(model: model, session: session)
                    .onChange(of: model.error) { if model.error == .challenge { session.requireChallenge() } }
            } else {
                VStack(spacing: 16) { AccountStatusView(session: session, challenge: { challenge = true }) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder private func postsContent(_ model: PostsModel, cache: MediaCacheService) -> some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                if let refreshNote { PostRefreshNoteRow(note: refreshNote) }
                if model.posts.isEmpty && model.isLoading { ProgressView("posts.loading").padding(32) }
                if !model.isLoading && model.visiblePosts.isEmpty && model.error == nil {
                    ContentUnavailableView("posts.empty", systemImage: "photo.on.rectangle", description: Text(LocalizedStringKey(model.blockedCount > 0 ? "posts.allHidden" : "posts.empty.help")))
                }
                if layout == "masonry" {
                    MasonryPosts(posts: model.visiblePosts, columnWidth: tileWidth) { tile($0, model: model, cache: cache, square: false) }
                } else if layout == "grid" {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 3)], spacing: 3) {
                        ForEach(model.visiblePosts) { tile($0, model: model, cache: cache, square: true) }
                    }
                } else {
                    ForEach(model.visiblePosts) { post in
                        VStack(alignment: .leading, spacing: 6) {
                            tile(post, model: model, cache: cache, square: false)
                            if layout == "timeline" {
                                HStack { Text(post.uploaderName ?? "").font(.headline); Spacer(); Text(NativeTimestamp.display(post.createdAt)).font(.caption).foregroundStyle(.secondary) }.padding(.horizontal)
                                if !post.description.isEmpty { Text(post.description).lineLimit(3).padding(.horizontal) }
                            }
                        }
                    }
                }
                if let error = model.error {
                    VStack(spacing: 12) {
                        Text(error.message)
                        if error == .challenge { Button("challenge.open") { challenge = true } }
                        else { Button("action.retry") { model.loadMore() } }
                    }.padding()
                } else if model.hasMore && !model.posts.isEmpty {
                    ProgressView().padding().onAppear { model.loadMore() }
                }
            }
            .padding(.horizontal, layout == "grid" || layout == "masonry" ? 3 : 0)
        }
        .nativePostSearchViewport(effectiveViewport)
        .refreshable {
            refreshNote = nil
            let note = await model.refresh()
            withAnimation(reduceMotion ? nil : .default) { refreshNote = note }
        }
        .postRefreshNoteLifetime($refreshNote, reduceMotion: reduceMotion)
        .onChange(of: model.query) { refreshNote = nil }
    }

    private func tile(_ post: Post, model: PostsModel, cache: MediaCacheService, square: Bool) -> some View {
        Button {
            if selection.isActive { selection.toggle(post.id) }
            else { open(post, model: model) }
        } label: {
            PostTile(post: post, cache: cache, blocked: model.isBlocked(post), fileState: .of(post, session: session), square: square, showInfo: showInfo)
                .overlay(alignment: .topTrailing) {
                    if selection.isActive { PostSelectionBadge(selected: selection.ids.contains(post.id)) }
                }
        }.buttonStyle(.plain)
        .postZoomSource(namespace: zoomNamespace, id: post.id)
        .accessibilityAddTraits(selection.ids.contains(post.id) ? .isSelected : [])
        .contextMenu {
            PostContextMenu(post: post, session: session, blocked: model.isBlocked(post),
                            exportDisabled: originalExport.downloading || originalExport.exported != nil,
                            isSelected: selection.ids.contains(post.id), select: { selection.toggle(post.id) }, open: {
                open(post, model: model)
            }, export: {
                guard model.sessionID == session.generation, !model.isBlocked(post), !post.isDeleted else { return }
                originalExport.start(post: post, context: cache.requestContext)
            })
        } preview: {
            PostContextPreview(post: post, cache: cache, blocked: model.isBlocked(post), fileState: .of(post, session: session))
        }
    }
    private func open(_ post: Post, model: PostsModel) {
        guard model.sessionID == session.generation, session.state == .ready else { return }
        model.selectedID = post.id
        navigation.open(.gallery(PostGalleryRoute(initialPostID: post.id, model: model, queryEditing: queryEditing, zoomNamespace: zoomNamespace)))
    }
    private func commitSearch(_ expression: String) {
        guard let model, model.sessionID == session.generation, session.state == .ready else { return }
        search = expression
        if persistsHomeQuery {
            do { try session.saveHomeQuery(expression) }
            catch { homeQuerySaveFailed = true }
        }
        model.search(expression)
    }

    private func configure() {
        guard session.state == .ready, let api = session.api, model?.sessionID != session.generation else { return }
        if configuredIdentity != session.identity?.id {
            search = initialQuery; configuredIdentity = session.identity?.id
        }
        let created = PostsModel(service: api, sessionID: session.generation, query: search,
                                 blacklist: session.preferences.blacklist, limit: session.preferences.pageSize)
        model = created; created.loadMore()
    }
}

struct PostTile: View {
    let post: Post
    let cache: MediaCacheService
    let blocked: Bool
    /// Computed by the caller from the full post; a context preview strips the post's sources.
    let fileState: PostFileState?
    let square: Bool
    let showInfo: Bool
    private var ratio: CGFloat { square ? 1 : post.width > 0 && post.height > 0 ? CGFloat(post.width) / CGFloat(post.height) : 1 }
    var body: some View {
        Rectangle().fill(.secondary.opacity(0.08))
            .aspectRatio(ratio, contentMode: .fit)
            .overlay {
                if blocked { Image(systemName: "eye.slash").foregroundStyle(.secondary) }
                else if let fileState { Image(systemName: fileState.symbol).foregroundStyle(.secondary) }
                else if let url = post.previewURL ?? post.sampleURL ?? post.fileURL {
                    cache.image(url).downsampling(size: CGSize(width: 1024, height: 1024))
                        .resizable().cancelOnDisappear(true).aspectRatio(contentMode: square ? .fill : .fit)
                } else { Image(systemName: PostFileState.unavailable.symbol).foregroundStyle(.secondary) }
            }
            .clipped()
            // Aspect-fill content can extend beyond its visible crop. Keep
            // touches within this tile so neighboring posts cannot intercept.
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if showInfo && !blocked {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up"); Text(post.score.formatted())
                        Spacer(minLength: 2)
                        if ["mp4", "webm"].contains(post.fileExtension) { Image(systemName: "play.fill") }
                        if post.favorited { Image(systemName: "heart.fill") }
                        Text(post.rating.uppercased())
                    }.font(.caption2.monospacedDigit()).foregroundStyle(.white).padding(5).background(.black.opacity(0.65))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("post.accessibility \(post.id)"))
            .accessibilityValue(blocked ? Text("post.hidden") : (fileState?.label).map { Text($0) } ?? Text(verbatim: ""))
    }
}

private struct MasonryPosts<Tile: View>: View {
    let posts: [Post]
    let columnWidth: Double
    @ViewBuilder let tile: (Post) -> Tile
    var body: some View {
        GeometryReader { geometry in
            let columns = max(1, Int(geometry.size.width / columnWidth))
            let buckets = distribute(columns: columns)
            HStack(alignment: .top, spacing: 3) {
                ForEach(buckets.indices, id: \.self) { column in
                    LazyVStack(spacing: 3) { ForEach(buckets[column]) { tile($0) } }
                }
            }
        }
        .frame(height: estimatedHeight)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measuredWidth = $0 }
    }
    @Environment(\.horizontalSizeClass) private var widthClass
    // Container width is measured once for the layout, while individual images
    // retain their server aspect ratios and lazy content creation.
    @State private var measuredWidth: CGFloat = 0
    private var estimatedHeight: CGFloat {
        let width = measuredWidth > 0 ? measuredWidth : (widthClass == .regular ? 768 : 390)
        let count = max(1, Int(width / columnWidth))
        let itemWidth = (width - CGFloat(count - 1) * 3) / CGFloat(count)
        return distribute(columns: count).map { $0.reduce(CGFloat(0)) { $0 + itemWidth * CGFloat(max(1, $1.height)) / CGFloat(max(1, $1.width)) + 3 } }.max() ?? 0
    }
    private func distribute(columns: Int) -> [[Post]] {
        var buckets = Array(repeating: [Post](), count: columns), heights = Array(repeating: 0.0, count: columns)
        for post in posts {
            let index = heights.indices.min(by: { heights[$0] < heights[$1] }) ?? 0
            buckets[index].append(post)
            heights[index] += Double(max(1, post.height)) / Double(max(1, post.width))
        }
        return buckets
    }
}
