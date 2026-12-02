import SwiftUI
import AVKit
import Kingfisher

struct PostDetailView: View {
    @Bindable var model: PostsModel
    let cache: MediaCacheService
    let session: AccountSession
    private let initialPostID: Int64
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @State private var playback = MediaPlaybackSession()
    @State private var fullscreen = false
    @State private var galleryPosition: ScrollPosition
    @State private var ownerIdentity: Identity?
    /// The opening grid's zoom source namespace; a post opened from a link has none.
    private let zoomNamespace: Namespace.ID?
    private var selection: Binding<Int64> { Binding(get: { model.selectedID ?? model.visiblePosts.first?.id ?? 0 }, set: { model.selectedID = $0 }) }

    init(initialPostID: Int64, model: PostsModel, cache: MediaCacheService, session: AccountSession, zoomNamespace: Namespace.ID? = nil) {
        self.model = model; self.cache = cache; self.session = session
        self.initialPostID = initialPostID; self.zoomNamespace = zoomNamespace
        _ownerIdentity = State(initialValue: session.identity)
        _galleryPosition = State(initialValue: ScrollPosition(id: initialPostID, anchor: .leading))
    }

    var body: some View {
        Group {
            if model.sessionID == session.generation && session.state == .ready {
                if #available(iOS 26.0, *) {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 0) {
                                ForEach(model.visiblePosts) { post in
                                    postPage(post)
                                        .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
                                        .scrollClipDisabled()
                                        // The horizontal viewport supplies height.
                                        // A vertical containerRelativeFrame uses the
                                        // full navigation container, including bars.
                                        .containerRelativeFrame(.horizontal)
                                        .frame(maxHeight: .infinity, alignment: .top)
                                        .id(post.id)
                                }
                            }
                            .scrollTargetLayout()
                        }
                        .scrollIndicators(.hidden)
                        .scrollTargetBehavior(.paging)
                        .scrollPosition($galleryPosition, anchor: .leading)
                        .scrollClipDisabled()
                        .onAppear {
                            // Reattach to the current page after navigation or
                            // session recovery. The binding alone can retain an
                            // ID while a newly created pager stays at offset zero.
                            let selected = model.selectedID ?? initialPostID
                            galleryPosition.scrollTo(id: selected, anchor: .leading)
                            proxy.scrollTo(selected, anchor: .leading)
                        }
                    }
                } else {
                    // iOS 18 retains its standard page container, bar material,
                    // and automatic content insets.
                    TabView(selection: selection) {
                        ForEach(model.visiblePosts) { post in
                            postPage(post).tag(post.id)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                }
            } else { ProgressView() }
        }
        .navigationTitle(Text("post.title \(model.selectedID ?? 0)"))
        .navigationBarTitleDisplayMode(.inline)
        .postBarAppearance()
        .postItemVisitTracking(model: model, session: session)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let id = model.selectedID, let base = session.identity.flatMap({ URL(string: $0.host) }) {
                    ShareLink(item: base.appending(path: "posts/\(id)")) { Image(systemName: "square.and.arrow.up").accessibilityLabel("action.share") }
                }
                Button("media.fullscreen", systemImage: "arrow.up.left.and.arrow.down.right") { fullscreen = true }
            }
        }
        .fullScreenCover(isPresented: $fullscreen) {
            FullscreenView(model: model, cache: cache, playback: playback, session: session)
        }
        .onChange(of: model.selectedID) {
            guard model.selectedID != nil else { dismiss(); return }
            if let selected = model.selectedID, galleryPosition.viewID(type: Int64.self) != selected {
                galleryPosition.scrollTo(id: selected, anchor: .leading)
            }
            preload()
        }
        .onChange(of: galleryPosition.viewID(type: Int64.self)) {
            // A pager can report nil during layout. It must never dismiss the
            // navigation destination, which has separate presentation state.
            if let id = galleryPosition.viewID(type: Int64.self), model.selectedID != id,
               model.visiblePosts.contains(where: { $0.id == id }) {
                model.selectedID = id
            }
        }
        .onChange(of: session.generation) {
            playback.stop(); model.cancel(); fullscreen = false
            if ownerIdentity != session.identity { model.selectedID = nil; dismiss() }
        }
        .onChange(of: session.state) { recoverSession() }
        .onChange(of: scenePhase) { playback.setSceneActive(scenePhase == .active) }
        .onAppear { recoverSession(); session.ownPlayback(playback) }
        .onDisappear { if !fullscreen { session.releasePlayback(playback) } }
        .task { preload() }
        // The system zoom also gives the interactive swipe-down dismissal. Its source follows the
        // visible post, so closing zooms back into that post's tile when the grid still shows it.
        .postZoomTransition(namespace: zoomNamespace, sourceID: model.selectedID ?? initialPostID)
    }
    private func postPage(_ post: Post) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PostMediaView(post: post, model: model, cache: cache, playback: playback,
                              active: model.selectedID == post.id && !fullscreen, fullscreen: false,
                              signedOut: session.identity?.username == nil)
                    .aspectRatio(post.width > 0 && post.height > 0 ? CGFloat(post.width) / CGFloat(post.height) : 1, contentMode: .fit)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("post-media-\(post.id)")
                PostMetadataView(post: post, model: model, cache: cache, session: session, blocked: model.isBlocked(post))
            }.padding(.bottom)
        }
    }
    private func preload() {
        guard let selected = model.selectedID, let index = model.visiblePosts.firstIndex(where: { $0.id == selected }) else { return }
        let neighbors = [index - 1, index + 1].compactMap { offset -> URL? in
            guard model.visiblePosts.indices.contains(offset) else { return nil }
            let post = model.visiblePosts[offset]
            guard !model.isBlocked(post), !post.isDeleted, !post.isVideo else { return nil }
            return post.sampleURL ?? post.previewURL
        }
        ImagePrefetcher(resources: neighbors.map(cache.resource), options: cache.options).start()
        if index >= model.visiblePosts.count - 2 { model.loadMore() }
    }
    private func recoverSession() {
        guard ownerIdentity == session.identity, session.state == .ready,
              model.sessionID != session.generation, let api = session.api else { return }
        model.reconnect(service: api, sessionID: session.generation, blacklist: session.preferences.blacklist)
        session.ownPlayback(playback)
        preload()
    }
}

struct FullscreenView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var model: PostsModel
    let cache: MediaCacheService
    let playback: MediaPlaybackSession
    let session: AccountSession
    @State private var chrome = true
    private var selection: Binding<Int64> { Binding(get: { model.selectedID ?? 0 }, set: { model.selectedID = $0 }) }
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if model.sessionID == session.generation && session.state == .ready {
                TabView(selection: selection) {
                ForEach(model.visiblePosts) { post in
                    PostMediaView(post: post, model: model, cache: cache, playback: playback,
                                  active: model.selectedID == post.id, fullscreen: true,
                                  signedOut: session.identity?.username == nil)
                        .tag(post.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: chrome ? .automatic : .never))
                .simultaneousGesture(TapGesture().onEnded { chrome.toggle() })
            }
            if chrome {
                Button("action.close", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly).font(.title3).padding(12)
                    .background(.ultraThinMaterial, in: Circle()).padding()
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(!chrome)
        .onChange(of: model.revision) { playback.stop(); dismiss() }
        .onChange(of: session.generation) { playback.stop(); dismiss() }
        .onChange(of: scenePhase) { playback.setSceneActive(scenePhase == .active) }
    }
}

private struct PostMediaView: View {
    let post: Post
    @Bindable var model: PostsModel
    let cache: MediaCacheService
    let playback: MediaPlaybackSession
    let active: Bool
    let fullscreen: Bool
    let signedOut: Bool
    @Environment(\.scenePhase) private var scenePhase
    @NativePreferenceStorage("media.muted") private var muted = true
    @NativePreferenceStorage("media.quality.height") private var qualityHeight = 0
    private var blocked: Bool { model.isBlocked(post) }
    private var loadKey: String { "\(post.id)-\(active)-\(blocked)-\(qualityHeight)" }

    var body: some View {
        Group {
            if blocked {
                VStack(spacing: 12) {
                    Label("post.hidden", systemImage: "eye.slash")
                    ForEach(model.deniers(post), id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                    Button("blacklist.revealOnce") { model.allowedPosts.insert(post.id) }
                }.padding()
            } else if post.isDeleted {
                ContentUnavailableView("post.deleted", systemImage: "trash", description: Text(post.deletionReason ?? String(localized: "post.deleted.help")))
            } else if post.isVideo && active {
                VStack(spacing: 8) {
                    switch playback.state {
                    case .idle, .loading: ProgressView("media.loading").frame(maxWidth: .infinity, maxHeight: .infinity)
                    case .ready:
                        GeometryReader { geometry in
                            VideoPlayer(player: playback.player)
                                .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { value in
                                    playback.seek(by: value.location.x < geometry.size.width / 2 ? -10 : 10)
                                })
                        }
                        HStack {
                            Button("media.seekBack", systemImage: "gobackward.10") { playback.seek(by: -10) }
                            Button("media.seekForward", systemImage: "goforward.10") { playback.seek(by: 10) }
                            Spacer()
                            Button(LocalizedStringKey(muted ? "media.unmute" : "media.mute"), systemImage: muted ? "speaker.slash" : "speaker.wave.2") { muted.toggle() }
                            Menu {
                                ForEach(Array(MediaPlaybackSession.variants(for: post).enumerated()), id: \.offset) { _, variant in
                                    Button {
                                        qualityHeight = variant.height ?? 0
                                        Task { await playback.load(post: post, preferred: variant, context: cache.requestContext) }
                                    } label: { Text("media.quality.resolution \(variant.height ?? 0) \(variant.container ?? "")") }
                                }
                            } label: { Image(systemName: "gearshape").accessibilityLabel("media.quality") }
                        }.buttonStyle(.borderless).padding(.horizontal)
                    case .unsupported: unsupported
                    case .failed:
                        VStack { Text("media.failed.description"); Button("action.retry") { Task { await load() } }; originalLink }
                    }
                }
            } else if post.fileExtension == "swf" { unsupported }
            else if let url = fullscreen ? (post.fileURL ?? post.sampleURL ?? post.previewURL) : (post.sampleURL ?? post.previewURL ?? post.fileURL) {
                if post.isVideo { cache.image(post.previewURL ?? url).resizable().aspectRatio(contentMode: .fit) }
                else if fullscreen { FullscreenZoomImage(post: post, url: url, cache: cache) }
                else {
                    cache.image(url)
                        .placeholder { progress in
                            // The grid's cached thumbnail stands in while the sample downloads.
                            ZStack {
                                if let preview = post.previewURL, preview != url {
                                    cache.image(preview).downsampling(size: CGSize(width: 1024, height: 1024)).onlyFromCache()
                                        .resizable().aspectRatio(contentMode: .fit)
                                }
                                FittedImageLoadBar(progress: .of(received: progress.completedUnitCount, total: progress.totalUnitCount),
                                                   content: CGSize(width: post.width, height: post.height))
                            }
                        }
                        .resizable().cancelOnDisappear(true).aspectRatio(contentMode: .fit)
                }
            } else {
                let state: PostFileState = signedOut ? .locked : .unavailable
                ContentUnavailableView(state.label, systemImage: state.symbol)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: loadKey) {
            playback.setSceneActive(scenePhase == .active)
            if active && !blocked && !post.isDeleted && post.isVideo { await load() }
            else if active { playback.stop() }
        }
        .onChange(of: muted) { playback.muted = muted }
    }
    private func load() async {
        playback.muted = muted
        let preferred = MediaPlaybackSession.preferredVariant(for: post, height: qualityHeight)
        await playback.load(post: post, preferred: preferred, context: cache.requestContext)
    }
    private var unsupported: some View {
        VStack(spacing: 12) {
            ContentUnavailableView("media.unsupported.title", systemImage: "play.slash", description: Text("media.unsupported.description"))
            originalLink
        }
    }
    @ViewBuilder private var originalLink: some View {
        if let url = post.fileURL {
            DownloadOriginalButton(post: post, context: cache.requestContext)
            Link("media.open.external", destination: url)
        }
    }
}

private struct PostMetadataView: View {
    let post: Post
    let model: PostsModel
    let cache: MediaCacheService
    let session: AccountSession
    let blocked: Bool
    private var context: MediaRequestContext { cache.requestContext }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PostActionsView(post: post, session: session)
            NavigationLink(value: AppRoute.comments(post.id)) {
                Label(post.commentCount.formatted(), systemImage: "bubble.right")
            }.font(.subheadline.monospacedDigit())
                .accessibilityLabel("route.comments").accessibilityValue(post.commentCount.formatted())
            if let uploader = post.uploaderName { NavigationLink(value: AppRoute.profile(uploader)) { Label(uploader, systemImage: "person") } }
            LabeledContent("post.rating", value: String(localized: post.rating == "s" ? "rating.s" : post.rating == "q" ? "rating.q" : "rating.e"))
            LabeledContent("post.dimensions", value: "\(post.width) × \(post.height)")
            LabeledContent("post.file", value: post.fileExtension.uppercased() + " · " + ByteCountFormatter.string(fromByteCount: post.fileSize, countStyle: .file))
            DownloadOriginalButton(post: post, context: context, blocked: blocked)
            SaveOriginalToPhotosButton(post: post, session: session, blocked: blocked)
            LabeledContent("post.uploaded", value: NativeTimestamp.display(post.createdAt))
            if let updated = post.updatedAt { LabeledContent("post.updated", value: NativeTimestamp.display(updated)) }
            if !post.description.isEmpty { FoldedDescription { NativeDTextContent(text: post.description, session: session) } }
            if let reason = post.deletionReason { Text(reason).foregroundStyle(.secondary) }
            if let parent = post.parentID { NavigationLink(value: AppRoute.post(parent)) { Text("post.parent \(parent)") } }
            ForEach(post.children, id: \.self) { child in
                // Children open in a swipeable gallery of their siblings.
                NavigationLink(value: AppRoute.relatedGallery(RelatedGalleryRoute(query: RelatedGallery.children(of: post.id), initialPostID: child,
                                                                                  knownChildren: post.children.count, filter: model.pageFilter))) {
                    Text("post.child \(child)")
                }
            }
            ForEach(post.poolIDs, id: \.self) { pool in NavigationLink(value: AppRoute.pool(pool)) { Text("post.pool \(pool)") } }
            if !post.sources.isEmpty {
                Divider(); Text("post.sources").font(.headline)
                ForEach(Array(post.sources.enumerated()), id: \.offset) { _, source in
                    let removed = source.hasPrefix("-")
                    let displayed = removed ? String(source.dropFirst()) : source
                    if let url = URL(string: displayed), ["https", "http"].contains(url.scheme ?? "") {
                        if removed {
                            Label { Text(displayed).strikethrough().foregroundStyle(.secondary).textSelection(.enabled).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }
                                icon: { SiteFavicon(url: displayed) }
                                .contextMenu {
                                    Button("source.copyLink", systemImage: "doc.on.doc") { UIPasteboard.general.string = displayed }
                                }
                        } else {
                            Label { Link(destination: url) { Text(displayed).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }.textSelection(.enabled) } icon: { SiteFavicon(url: displayed) }
                                .contextMenu {
                                    Link("action.open", destination: url)
                                    Button("source.copyLink", systemImage: "doc.on.doc") { UIPasteboard.general.string = displayed }
                                }
                        }
                    } else { Text(displayed).strikethrough(removed).foregroundStyle(.secondary).textSelection(.enabled) }
                }
            }
            ArtistRecommendationsView(post: post, model: model, session: session, cache: cache)
            ForEach(TagCategory.sections(post.tags), id: \.self) { category in
                Divider()
                Text(category.capitalized).font(.headline)
                TagFlowLayout {
                    ForEach(post.tags[category] ?? [], id: \.self) { tag in
                        NativeTagLink(tag: tag, session: session, category: TagCategory(name: category),
                                      mark: TagMark.resolve(tag: tag, blacklist: session.preferences.blacklist, follows: session.savedExpressions))
                    }
                }
            }
        }.padding(.horizontal)
    }
}

/// The original in the zoomable fullscreen viewer, starting from the copy already in memory.
private struct FullscreenZoomImage: View {
    let post: Post
    let url: URL
    let cache: MediaCacheService
    @State private var progress: ImageLoadProgress? = .indeterminate
    var body: some View {
        ZoomImageView(url: url, options: cache.options, cacheKey: cache.resource(url).cacheKey,
                      placeholder: cache.cachedPreview(for: post),
                      onProgress: { received, total in
                          // Kingfisher can answer from its cache inside a view update.
                          Task { @MainActor in if progress != nil { progress = .of(received: received, total: total) } }
                      },
                      onFinished: { _ in Task { @MainActor in progress = nil } })
            .overlay {
                if let progress { FittedImageLoadBar(progress: progress, content: CGSize(width: post.width, height: post.height)) }
            }
    }
}

extension View {
    @ViewBuilder func postZoomTransition(namespace: Namespace.ID?, sourceID: Int64) -> some View {
        if let namespace { navigationTransition(.zoom(sourceID: sourceID, in: namespace)) } else { self }
    }
    /// A grid tile the post detail zooms out of and back into.
    @ViewBuilder func postZoomSource(namespace: Namespace.ID?, id: Int64) -> some View {
        if let namespace { matchedTransitionSource(id: id, in: namespace) } else { self }
    }
}

extension Post { var isVideo: Bool { ["webm", "mp4"].contains(fileExtension.lowercased()) } }

struct SinglePostView: View {
    let id: Int64
    let session: AccountSession
    @State private var model: PostsModel?
    var body: some View {
        Group {
            if let model, model.sessionID == session.generation, session.state == .ready, model.selectedID != nil, let cache = session.mediaCache {
                PostDetailView(initialPostID: id, model: model, cache: cache, session: session)
            } else if let error = model?.error {
                ContentUnavailableView { Label("media.failed.title", systemImage: "exclamationmark.triangle") }
                    description: { Text(error.message) }
                    actions: { Button("action.retry") { model?.loadSingle(id: id) } }
            } else { ProgressView("posts.loading") }
        }
        .task { configure() }
        .onChange(of: session.state) { configure() }
        .onChange(of: session.generation) { model?.cancel(); model = nil; configure() }
    }
    private func configure() {
        guard session.state == .ready, let api = session.api, model?.sessionID != session.generation else { return }
        let created = PostsModel(service: api, sessionID: session.generation, query: "", blacklist: session.preferences.blacklist, limit: session.preferences.pageSize)
        model = created; created.loadSingle(id: id)
    }
}
