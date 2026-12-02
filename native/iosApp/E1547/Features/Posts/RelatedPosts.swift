import SwiftUI

/// Swipeable galleries opened from a post: its children, or the posts
/// recommended beside it.
enum RelatedGallery {
    /// e621's page maximum, also the reference's child page size.
    static let pageLimit = 320

    static func children(of parentID: Int64) -> String { "parent:\(parentID) order:id" }
    static func ids(_ ids: [Int64]) -> String { "id:" + ids.map(String.init).joined(separator: ",") }

    /// The ids of a lone `id:a,b,...` query in their given order; nil for any other query.
    static func orderedIDs(_ query: String) -> [Int64]? {
        let term = query.trimmingCharacters(in: .whitespaces)
        guard term.hasPrefix("id:"), term.contains(","), !term.contains(where: \.isWhitespace) else { return nil }
        let ids = term.dropFirst(3).split(separator: ",", omittingEmptySubsequences: false).map { Int64($0) }
        guard !ids.contains(nil) else { return nil }
        return ids.compactMap { $0 }
    }
    static func arrange(_ posts: [Post], by ids: [Int64]) -> [Post] {
        let table = Dictionary(posts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { table[$0] }
    }
    /// An id list is one request; known children that fit a page need no second one.
    static func isSinglePage(_ query: String, knownChildren: Int) -> Bool {
        orderedIDs(query) != nil || (query.hasPrefix("parent:") && (1...pageLimit).contains(knownChildren))
    }
}

/// The originating page's blacklist exceptions travel with a related gallery.
struct PostPageFilter: Hashable, Sendable {
    var enabled = true
    var allowedRules: Set<String> = []
    var allowedPosts: Set<Int64> = []
    var favoriteBypass = false
}
extension PostsModel {
    var pageFilter: PostPageFilter {
        PostPageFilter(enabled: blacklistEnabled, allowedRules: allowedRules, allowedPosts: allowedPosts, favoriteBypass: favoriteBypass)
    }
}

struct RelatedGalleryRoute: Hashable, Sendable {
    let query: String
    let initialPostID: Int64
    var knownChildren = 0
    var filter = PostPageFilter()
}

/// Loads a related gallery and opens it on the tapped post. A post its own
/// gallery does not contain still opens, on its own.
struct RelatedGalleryView: View {
    let route: RelatedGalleryRoute
    let session: AccountSession
    @State private var model: PostsModel?
    @State private var opened = false
    @State private var alone = false
    var body: some View {
        Group {
            if alone {
                SinglePostView(id: route.initialPostID, session: session)
            } else if opened, let model, let cache = session.mediaCache {
                // The detail view owns session recovery once it is shown.
                PostDetailView(initialPostID: route.initialPostID, model: model, cache: cache, session: session)
            } else { ProgressView("posts.loading") }
        }
        .task(id: "\(session.generation)-\(session.state == .ready)") { await open() }
    }
    private func open() async {
        guard !alone, !opened, session.state == .ready, let api = session.api else { return }
        model?.cancel()
        let limit = route.query.hasPrefix("parent:") ? RelatedGallery.pageLimit : session.preferences.pageSize
        let created = PostsModel(service: api, sessionID: session.generation, query: route.query,
                                 blacklist: session.preferences.blacklist, limit: limit, favoriteBypass: route.filter.favoriteBypass)
        created.blacklistEnabled = route.filter.enabled
        created.allowedRules = route.filter.allowedRules
        created.allowedPosts = route.filter.allowedPosts
        created.singlePage = RelatedGallery.isSinglePage(route.query, knownChildren: route.knownChildren)
        created.orderedIDList = true
        model = created
        let shown = await created.openGallery(at: route.initialPostID)
        guard !Task.isCancelled, model === created else { return }
        if shown { opened = true } else { created.cancel(); alone = true }
    }
}

enum ArtistRecommendations {
    static let placeholders = 6
    static let minimumTile: CGFloat = 100
    /// Recommendations follow the page's blacklist, including its exceptions.
    @MainActor static func visible(_ posts: [PostSummary], model: PostsModel) -> [PostSummary] {
        posts.filter { !model.isBlocked($0.post) }
    }
}

/// Reference `ArtistRecommendations`: one row of square tiles that fit the
/// width; hidden on failure or when nothing remains to show.
struct ArtistRecommendationsView: View {
    let post: Post
    let model: PostsModel
    let session: AccountSession
    let cache: MediaCacheService
    @State private var failed = false
    @State private var width: CGFloat = 0
    private var artists: [String] { ArtistTags.filter(post.tags["artist"] ?? []) }
    /// The gallery keeps loaded results, so a revisited page shows them without placeholders.
    private var shown: [PostSummary]? {
        model.cachedArtistRecommendations(for: post.id, session: session.generation).map { ArtistRecommendations.visible($0, model: model) }
    }
    var body: some View {
        if !artists.isEmpty, !failed, shown?.isEmpty != true {
            VStack(alignment: .leading, spacing: 8) {
                Divider()
                HStack(alignment: .firstTextBaseline) {
                    Text("post.recommendations.artist").font(.headline).lineLimit(1)
                    Spacer()
                    NavigationLink(value: AppRoute.search(ArtistTags.search(artists))) {
                        HStack(spacing: 4) {
                            Text("post.recommendations.seeAll")
                            Image(systemName: "arrow.forward").accessibilityHidden(true)
                        }
                    }.font(.subheadline)
                }
                tiles
            }
            .task(id: "\(post.id)-\(session.generation)") { await load() }
        }
    }
    @ViewBuilder private var tiles: some View {
        if let shown { row(shown) }
        else { row(nil).accessibilityElement(children: .ignore).accessibilityLabel(Text("posts.loading")) }
    }
    private func row(_ shown: [PostSummary]?) -> some View {
        let slots = max(1, Int(width / ArtistRecommendations.minimumTile))
        return HStack(spacing: 6) {
            ForEach(0..<slots, id: \.self) { index in
                Group {
                    if let shown {
                        if index < shown.count { tile(shown[index], ids: shown.map(\.id)) } else { Color.clear }
                    } else if index < ArtistRecommendations.placeholders {
                        RoundedRectangle(cornerRadius: 8).fill(Color(uiColor: .secondarySystemFill))
                    } else { Color.clear }
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
    private func tile(_ summary: PostSummary, ids: [Int64]) -> some View {
        NavigationLink(value: AppRoute.relatedGallery(RelatedGalleryRoute(query: RelatedGallery.ids(ids),
                                                                          initialPostID: summary.id, filter: model.pageFilter))) {
            PostTile(post: summary.post, cache: cache, blocked: false, fileState: .of(summary.post, session: session), square: true, showInfo: false)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain)
    }
    private func load() async {
        guard session.state == .ready, let api = session.api else { return }
        let generation = session.generation
        do {
            try await model.artistRecommendations(for: post.id, session: generation) { try await api.artistRecommendations(postID: $0) }
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, generation == session.generation else { return }
            failed = true
        }
    }
}

/// The reference folds descriptions after 15 lines unless the fold would hide
/// 4 lines or fewer.
enum DescriptionFold {
    static let lines: CGFloat = 15
    static let tolerance: CGFloat = 4
    static func overflows(content: CGFloat, line: CGFloat) -> Bool { content > line * (lines + tolerance) }
    /// The displayed height limit; nil shows the whole description.
    static func height(content: CGFloat, line: CGFloat, expanded: Bool) -> CGFloat? {
        !expanded && overflows(content: content, line: line) ? line * lines : nil
    }
}

/// Reference `DTextFold`: a long description stops behind a fade until expanded.
struct FoldedDescription<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var expanded = false
    @State private var contentHeight: CGFloat = 0
    // Body text sits on a 22 point line at the default text size.
    @ScaledMetric(relativeTo: .body) private var line = 22.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let limit = DescriptionFold.height(content: contentHeight, line: line, expanded: expanded)
        VStack(alignment: .leading, spacing: 4) {
            // A clipped view still takes taps on its overflow, so the folded links
            // stay inside a fixed scroll view, which also clips hit testing.
            ScrollView(.vertical) {
                content
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollDisabled(true)
            .scrollIndicators(.hidden)
            .frame(height: limit ?? contentHeight, alignment: .top)
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    if limit != nil {
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: line)
                    }
                }
            }
            if DescriptionFold.overflows(content: contentHeight, line: line) {
                Button(LocalizedStringKey(expanded ? "post.description.showLess" : "post.description.showMore")) {
                    withAnimation(reduceMotion ? nil : .default) { expanded.toggle() }
                }.buttonStyle(.borderless)
            }
        }
    }
}
