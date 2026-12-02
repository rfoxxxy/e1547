import Foundation
import Observation

struct NativePool: Identifiable, Sendable, Equatable {
    let id: Int64
    let name: String
    let description: String
    let postIDs: [Int64]
    let postCount: Int
    let active: Bool
    let createdAt: String
    let updatedAt: String?
}

@MainActor protocol PoolServing {
    func pool(id: Int64) async throws -> NativePool
    func pools(page: Int, limit: Int, query: [String: String]) async throws -> [NativePool]
}
extension NativeAPI: PoolServing {}

/// Metadata and the loaded post pages belong to the pool route, not to each
/// appearance of that route after its gallery is popped.
@MainActor @Observable final class PoolDetailModel {
    let id: Int64
    private(set) var pool: NativePool?
    private(set) var posts: PostsModel?
    private(set) var error: NativeAPIError?
    private(set) var generation: UUID?
    private(set) var poolOrder: Bool
    private var request = UUID()

    init(id: Int64, initialNewest: Bool = false) { self.id = id; poolOrder = !initialNewest }

    func load(service: any PoolServing & PostServing, generation: UUID, blacklist: String, pageSize: Int) async {
        if self.generation != generation { invalidate(); self.generation = generation }
        // The same model carries paging, selected gallery ID, temporary
        // blacklist exceptions, and the ScrollView's structural identity.
        guard posts == nil else { return }
        let request = UUID(); self.request = request; error = nil
        do {
            let value = try await service.pool(id: id)
            try Task.checkCancellation()
            guard self.generation == generation, self.request == request else { return }
            pool = value
            configurePosts(service: service, blacklist: blacklist, pageSize: pageSize)
        } catch is CancellationError { }
        catch {
            guard self.generation == generation, self.request == request else { return }
            self.error = error as? NativeAPIError ?? .transport
        }
    }
    func setPoolOrder(_ value: Bool, service: any PostServing, generation: UUID, blacklist: String, pageSize: Int) {
        guard poolOrder != value, self.generation == generation else { return }
        poolOrder = value
        configurePosts(service: service, blacklist: blacklist, pageSize: pageSize)
    }
    func invalidate() {
        request = UUID(); posts?.cancel(); posts = nil; pool = nil; error = nil; generation = nil
    }
    private func configurePosts(service: any PostServing, blacklist: String, pageSize: Int) {
        guard let pool, let generation else { return }
        let source: any PostServing = poolOrder ? OrderedPoolPosts(pool: pool, service: service) : service
        let query = "pool:\(id) order:\(poolOrder ? "pool" : "new")"
        if let posts {
            posts.updateBlacklist(blacklist); posts.setPageSize(pageSize)
            posts.replaceSource(source, query: query)
            return
        }
        let model = PostsModel(service: source, sessionID: generation, query: query,
                               blacklist: blacklist, limit: pageSize)
        posts = model; model.loadMore()
    }
}

/// Page boundaries use the pool's IDs, not returned metadata. Missing IDs cannot
/// end a pool early, and the server's response order never reorders a comic.
@MainActor final class OrderedPoolPosts: PostServing {
    let pool: NativePool
    private let service: any PostServing
    var postState: PostMutationStore? { service.postState }
    init(pool: NativePool, service: any PostServing) { self.pool = pool; self.service = service }
    func reconnecting(to service: any PostServing) -> any PostServing {
        OrderedPoolPosts(pool: pool, service: service)
    }
    func post(id: Int64) async throws -> Post { try await service.post(id: id) }
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
        guard page > 0, limit > 0 else { throw NativeAPIError.validation }
        let (lower, overflow) = (page - 1).multipliedReportingOverflow(by: limit)
        guard !overflow, lower < pool.postIDs.count else { return PostPage(posts: [], page: page, rawCount: 0) }
        let ids = Array(pool.postIDs[lower..<min(lower + min(limit, pool.postIDs.count - lower), pool.postIDs.count)])
        let filters = SearchExpression(raw: query["tags"] ?? "").tokens.filter {
            $0 != "pool:\(pool.id)" && $0 != "order:pool"
        }.joined(separator: " ")
        var values: [Post] = []
        // This is the reference/API's actual ID request maximum, not a UI cap.
        for offset in stride(from: 0, to: ids.count, by: 320) {
            let chunk = Array(ids[offset..<min(offset + 320, ids.count)])
            var scopedQuery = query
            scopedQuery["tags"] = "id:" + chunk.map(String.init).joined(separator: ",") + (filters.isEmpty ? "" : " " + filters)
            let response = try await service.posts(page: 1, limit: chunk.count, query: scopedQuery)
            try Task.checkCancellation()
            let table = Dictionary(response.posts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            values += chunk.compactMap { table[$0] }
        }
        return PostPage(posts: values, page: page, rawCount: ids.count)
    }
}

@MainActor @Observable final class PoolsModel {
    private let service: any PoolServing
    private let coverService: (any PostServing)?
    private(set) var pools: [NativePool] = []
    /// Each page's covers, by post ID, including hidden posts.
    private(set) var covers: [Int64: Post] = [:]
    private(set) var isLoading = false
    private(set) var error: NativeAPIError?
    private(set) var hasMore = true
    private var page = 1
    private(set) var query: [String: String] = [:]
    private var generation = UUID()
    private var task: Task<Void, Never>?
    private var coverTasks: [Task<Void, Never>] = []
    init(service: any PoolServing, covers: (any PostServing)? = nil) { self.service = service; coverService = covers }
    func search(_ query: [String: String]) {
        task?.cancel(); cancelCovers(); generation = UUID(); self.query = query
        pools = []; covers = [:]; page = 1; hasMore = true; isLoading = false; loadMore()
    }
    func loadMore() {
        guard !isLoading, hasMore else { return }
        isLoading = true
        let generation = generation, page = page, query = query
        task = Task {
            defer { if self.generation == generation { self.isLoading = false } }
            do {
                let values = try await service.pools(page: page, limit: 75, query: query)
                try Task.checkCancellation()
                guard self.generation == generation else { return }
                var known = Set(pools.map(\.id))
                let added = values.filter { known.insert($0.id).inserted }
                pools += added
                self.page += 1; hasMore = !values.isEmpty; error = nil
                loadCovers(for: added, generation: generation)
            } catch is CancellationError { }
            catch { if self.generation == generation { self.error = error as? NativeAPIError ?? .transport } }
        }
    }
    func refresh() async { search(query); await task?.value }
    func waitForLoading() async {
        await task?.value
        for cover in coverTasks { await cover.value }
    }
    func cancel() { generation = UUID(); task?.cancel(); task = nil; cancelCovers(); isLoading = false }
    private func cancelCovers() { coverTasks.forEach { $0.cancel() }; coverTasks = [] }
    /// One request per page; a failed request leaves its covers empty.
    private func loadCovers(for pools: [NativePool], generation: UUID) {
        guard let coverService else { return }
        let ids = PoolCovers.coverIDs(pools, known: Set(covers.keys))
        guard !ids.isEmpty else { return }
        coverTasks.append(Task {
            do {
                let found = try await coverService.posts(page: 1, limit: ids.count, query: ["tags": PoolCovers.query(ids)]).posts
                try Task.checkCancellation()
                guard self.generation == generation else { return }
                for post in found where ids.contains(post.id) { covers[post.id] = post }
                #if DEBUG
                print("[PoolsModel] covers_loaded: requested=\(ids.count) found=\(found.count)")
                #endif
            } catch {
                #if DEBUG
                print("[PoolsModel] covers_failed: requested=\(ids.count) error=\(error)")
                #endif
            }
        })
    }
}
