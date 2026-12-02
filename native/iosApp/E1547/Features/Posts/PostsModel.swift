import Foundation
import Observation
import OSLog

struct PostPage: Sendable { let posts: [Post]; let page: Int; let rawCount: Int }
struct PostTag: Identifiable, Sendable, Equatable { let id: Int64; let name: String; let count: Int; let category: Int }
@MainActor protocol PostServing {
    var postState: PostMutationStore? { get }
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage
    func post(id: Int64) async throws -> Post
    func reconnecting(to service: any PostServing) -> any PostServing
}

extension PostServing {
    var postState: PostMutationStore? { nil }
    func reconnecting(to service: any PostServing) -> any PostServing { service }
}

@MainActor @Observable final class PostsModel {
    private(set) var sessionID: UUID
    private(set) var limit: Int
    private var preferredLimit: Int
    let favoriteBypass: Bool
    private var service: any PostServing
    private var loadedPosts: [Post] = []
    var posts: [Post] { loadedPosts.map { service.postState?.posts[$0.id] ?? $0 } }
    private(set) var query: String
    private(set) var isLoading = false
    private(set) var hasMore = true
    private(set) var error: NativeAPIError?
    private(set) var revision = UUID()
    private(set) var nextPage = 1
    /// The post IDs of the first page as loaded, for a pulled refresh to compare.
    private(set) var firstPageIDs: [Int64]?
    var selectedID: Int64?
    var showBlocked = false
    var blacklistEnabled = true
    var allowedRules: Set<String> = []
    var allowedPosts: Set<Int64> = []
    /// A related gallery skips blacklisted posts like the grid, but never the
    /// post it was opened on. That post keeps its hidden overlay.
    var pinnedPostID: Int64?
    /// Known children that fit one page need no request for a second one.
    var singlePage = false
    /// A related gallery's lone `id:a,b,...` query is one request whose results
    /// keep the list's order. A typed id search pages like any other search.
    var orderedIDList = false
    /// "From the artist" results per post and session. Pages are rebuilt as the
    /// pager moves, so the gallery keeps them for a revisited page.
    private var artistRecommendationCache: [ArtistRecommendationKey: [PostSummary]] = [:]
    private struct ArtistRecommendationKey: Hashable { let postID: Int64; let session: UUID }
    private var rules: [String]
    private var task: Task<Void, Never>?
    private let logger = Logger(subsystem: "me.alexsyw.e1547", category: "posts")

    init(service: any PostServing, sessionID: UUID, query: String, blacklist: String, limit: Int, favoriteBypass: Bool = false) {
        self.favoriteBypass = favoriteBypass
        self.service = service; self.sessionID = sessionID; self.query = query
        self.rules = blacklist.components(separatedBy: .newlines); self.limit = limit; self.preferredLimit = limit
    }
    var visiblePosts: [Post] { showBlocked ? posts : posts.filter { $0.id == pinnedPostID || !isBlocked($0) } }
    var blockedCount: Int { posts.filter(isBlocked).count }
    var blockedRules: [String] { Array(Set(posts.flatMap { BlacklistMatcher.deniers(for: $0, rules: rules) })).sorted() }
    var countedTags: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for tag in posts.flatMap({ $0.tags.values.flatMap { $0 } }) { counts[tag, default: 0] += 1 }
        return counts.map { (name: $0.key, count: $0.value) }.sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
    }
    func deniers(_ post: Post) -> [String] { BlacklistMatcher.deniers(for: post, rules: rules).filter { !allowedRules.contains($0) } }
    func isBlocked(_ post: Post) -> Bool { !(favoriteBypass && post.favoriteStateKnown && post.favorited) && blacklistEnabled && !allowedPosts.contains(post.id) && !deniers(post).isEmpty }

    func updateBlacklist(_ blacklist: String) {
        rules = blacklist.components(separatedBy: .newlines)
        #if DEBUG
        logger.debug("posts.blacklist.updated rules=\(self.rules.count) allowedRules=\(self.allowedRules.count) allowedPosts=\(self.allowedPosts.count) enabled=\(self.blacklistEnabled)")
        #endif
        if let selectedID, let post = posts.first(where: { $0.id == selectedID }), isBlocked(post) { self.selectedID = nil }
    }

    func loadSingle(id: Int64) {
        task?.cancel(); revision = UUID(); hasMore = false; isLoading = true; error = nil
        let revision = revision
        task = Task { [weak self] in
            guard let self else { return }
            defer { if self.revision == revision { self.isLoading = false } }
            do {
                let post = try await self.service.post(id: id)
                try Task.checkCancellation()
                guard self.revision == revision else { return }
                self.loadedPosts = [post]; self.showBlocked = true; self.selectedID = post.id
            } catch is CancellationError { }
            catch { if self.revision == revision { self.error = error as? NativeAPIError ?? .transport } }
        }
    }

    func search(_ expression: String) {
        task?.cancel(); revision = UUID(); query = expression
        limit = preferredLimit
        loadedPosts = []; selectedID = nil; nextPage = 1; hasMore = true; isLoading = false; error = nil; firstPageIDs = nil
        // The filter belongs to this page, including refreshes and query changes.
        #if DEBUG
        logger.debug("posts.reload allowedRules=\(self.allowedRules.count) allowedPosts=\(self.allowedPosts.count) showBlocked=\(self.showBlocked)")
        #endif
        loadMore()
    }
    /// Replace a page's query source without replacing its temporary filter.
    func replaceSource(_ service: any PostServing, query: String) {
        self.service = service
        search(query)
    }
    /// Changing a numbered page's size mid-list would skip or repeat posts.
    /// Adopt the preference only when starting a fresh query or reload.
    func setPageSize(_ value: Int) { if value > 0 { preferredLimit = value } }
    func loadMore() {
        guard !isLoading, hasMore else { return }
        let revision = revision
        isLoading = true
        task = Task { [weak self] in await self?.fetchNext(revision: revision) }
    }
    /// Reloads from the first page; the note says how the refresh went, if anything is worth saying.
    @discardableResult func refresh() async -> PostRefreshNote? {
        let before = firstPageIDs
        search(query)
        let revision = revision
        await task?.value
        guard self.revision == revision, !Task.isCancelled else { return nil }
        let note = PostRefreshNote.after(before: before, after: firstPageIDs, failed: error != nil)
        #if DEBUG
        print("[PostsModel] refresh_settled: failed=\(error != nil) before=\(before?.count ?? -1) after=\(firstPageIDs?.count ?? -1) note=\(String(describing: note))")
        #endif
        return note
    }
    /// Loads a related gallery's first page. False when the opened post is not
    /// among its results; the caller then opens that post on its own.
    func openGallery(at id: Int64) async -> Bool {
        pinnedPostID = id
        search(query); await task?.value
        guard !Task.isCancelled, visiblePosts.contains(where: { $0.id == id }) else { return false }
        selectedID = id
        return true
    }
    func waitForLoading() async { await task?.value }
    func cachedArtistRecommendations(for postID: Int64, session: UUID) -> [PostSummary]? {
        artistRecommendationCache[ArtistRecommendationKey(postID: postID, session: session)]
    }
    /// Requests a post's recommendations only if this session has not loaded them yet.
    @discardableResult func artistRecommendations(for postID: Int64, session: UUID,
                                                  fetch: @MainActor @Sendable (Int64) async throws -> [PostSummary]) async throws -> [PostSummary] {
        let key = ArtistRecommendationKey(postID: postID, session: session)
        if let cached = artistRecommendationCache[key] {
            #if DEBUG
            logger.debug("posts.artistRecommendations.cached post=\(postID) count=\(cached.count)")
            #endif
            return cached
        }
        let posts = try await fetch(postID)
        artistRecommendationCache[key] = posts
        return posts
    }
    func cancel() { revision = UUID(); task?.cancel(); task = nil; isLoading = false }

    /// The native session owner calls this only after recovering the same
    /// identity. Keep the displayed page snapshot and its selected post.
    func reconnect(service: any PostServing, sessionID: UUID, blacklist: String) {
        guard self.sessionID != sessionID else { return }
        cancel()
        self.service = self.service.reconnecting(to: service); self.sessionID = sessionID; error = nil
        if let state = self.service.postState {
            state.ingest(loadedPosts.filter { state.posts[$0.id] == nil })
        }
        if rules != blacklist.components(separatedBy: .newlines) { updateBlacklist(blacklist) }
    }

    private func fetchNext(revision: UUID) async {
        defer { if self.revision == revision { isLoading = false } }
        do {
            repeat {
                let ordered = orderedIDList ? RelatedGallery.orderedIDs(query) : nil
                let pageLimit = ordered.map { min($0.count, RelatedGallery.pageLimit) } ?? limit
                let response = try await service.posts(page: nextPage, limit: pageLimit, query: ["tags": query])
                try Task.checkCancellation()
                guard self.revision == revision else { return }
                var known = Set(posts.map(\.id))
                let incoming = ordered.map { RelatedGallery.arrange(response.posts, by: $0) } ?? response.posts
                if nextPage == 1 { firstPageIDs = incoming.map(\.id) }
                loadedPosts.append(contentsOf: incoming.filter { known.insert($0.id).inserted })
                nextPage = response.page + 1
                // The reference ends on an empty RAW page, never on a short or filtered page.
                hasMore = ordered == nil && !singlePage && response.rawCount > 0
                error = nil
            } while hasMore && visiblePosts.isEmpty
        } catch is CancellationError { }
        catch {
            guard self.revision == revision else { return }
            self.error = error as? NativeAPIError ?? .transport
        }
    }
}

/// The note a pulled refresh of a post list leaves where its indicator was.
enum PostRefreshNote: Equatable {
    case upToDate, failed

    /// The reference keeps a completed refresh header with a note for 1400 ms.
    static let visible: Duration = .milliseconds(1400)

    /// The reference compares the first page of post IDs before and after the refresh.
    static func after(before: [Int64]?, after: [Int64]?, failed: Bool) -> PostRefreshNote? {
        if failed { return .failed }
        if let before, before == after { return .upToDate }
        return nil
    }

    var text: LocalizedStringResource {
        switch self {
        case .upToDate: "posts.refresh.upToDate"
        case .failed: "posts.refresh.failed"
        }
    }
}
