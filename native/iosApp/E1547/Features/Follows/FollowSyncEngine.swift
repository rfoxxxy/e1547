import Foundation

struct NativeTagAlias: Sendable { let antecedent: String; let consequent: String; let status: String }
@MainActor protocol FollowRemote {
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage
    func aliases(tag: String) async throws -> [NativeTagAlias]
    func pool(id: Int64) async throws -> NativePool
}
extension NativeAPI: FollowRemote {}

@MainActor final class FollowSyncEngine {
    let identity: Identity
    private let repository: FollowRepository
    private let remote: any FollowRemote
    private let networkRevision: UUID
    private let minimumStep: Duration
    private let now: () -> Date
    init(identity: Identity, repository: FollowRepository, remote: any FollowRemote,
         minimumStep: Duration = .milliseconds(500), now: @escaping () -> Date = Date.init) {
        self.identity = identity; self.repository = repository; self.remote = remote
        networkRevision = repository.store.networkRevision(for: identity.id)
        self.minimumStep = minimumStep; self.now = now
    }
    func run(force: Bool = false, queueNotifications: Bool = false, progress: (Int, Int) -> Void = { _, _ in }) async throws -> [FollowSyncEvent] {
        try check()
        if force { try repository.forceReset(for: identity.id) }
        var pending = try repository.all(for: identity.id).filter { $0.isDue(at: now()) }
        let total = pending.count
        var completed = 0, events: [FollowSyncEvent] = []
        progress(completed, total)
        while !pending.isEmpty {
            try check()
            let singles = Array(pending.filter(\.isSingle).prefix(40))
            if !singles.isEmpty {
                let limit = singles.count * 5
                let response = try await step { try await self.remote.posts(page: 1, limit: limit, query: ["tags": singles.map { "~" + $0.expression }.joined(separator: " ")]) }
                var aliases = Dictionary(uniqueKeysWithValues: singles.compactMap { value in value.alias.map { (value.id, $0) } })
                func assigned(_ value: SavedExpression) -> [Post] {
                    let tag = aliases[value.id] ?? value.expression
                    return response.posts.filter { BlacklistMatcher.hasTag(tag.lowercased(), post: $0) }
                }
                func hasLeftovers() -> Bool {
                    let picked = Set(singles.flatMap { assigned($0).map(\.id) })
                    return response.posts.contains { !picked.contains($0.id) }
                }
                if hasLeftovers() {
                    for value in singles where assigned(value).isEmpty {
                        let values = try await step { try await self.remote.aliases(tag: value.expression) }
                        let alias = values.first { $0.status != "deleted" }?.consequent
                        if alias != value.alias {
                            aliases[value.id] = alias
                            try check(); try repository.setAlias(alias, snapshot: value)
                        }
                        if !hasLeftovers() { break }
                    }
                }
                var updatedIDs: Set<UUID> = []
                for value in singles {
                    let posts = assigned(value)
                    let complete = posts.count >= 5 || posts.contains { $0.id == value.latestPostID } || response.rawCount < limit
                    guard complete else { continue }
                    try check()
                    let allowed = try filter(posts)
                    let alias = aliases[value.id]
                    if let event = try repository.apply(snapshot: value, posts: allowed, alias: alias,
                        aliasChanged: alias != value.alias, pool: nil, missingPool: false, now: now(), queueNotification: queueNotifications) { events.append(event) }
                    updatedIDs.insert(value.id); completed += 1
                }
                if updatedIDs.isEmpty {
                    // Inconsistent alias/query results must not cause the same
                    // unproductive batch to loop forever. Keep these rows due.
                    let deferred = Set(singles.map(\.id))
                    pending.removeAll { deferred.contains($0.id) }
                } else { pending.removeAll { updatedIDs.contains($0.id) } }
            } else if let value = pending.first {
                let response = try await step { try await self.remote.posts(page: 1, limit: 5, query: ["tags": value.expression]) }
                var pool: NativePool?, missingPool = false
                if value.title == nil, let id = value.poolID {
                    do { pool = try await step { try await self.remote.pool(id: id) } }
                    catch let failure as NativeAPIError where failure == .http(status: 404) { missingPool = true }
                }
                try check()
                if let event = try repository.apply(snapshot: value, posts: filter(response.posts), alias: nil,
                    aliasChanged: false, pool: pool, missingPool: missingPool, now: now(), queueNotification: queueNotifications) { events.append(event) }
                pending.removeFirst(); completed += 1
            }
            let current = Dictionary(uniqueKeysWithValues: try repository.all(for: identity.id).map { ($0.id, $0) })
            pending = pending.compactMap { current[$0.id] }.filter { $0.isDue(at: now()) }
            progress(completed, total)
        }
        try check()
        return events
    }
    private func check() throws {
        try Task.checkCancellation()
        guard repository.store.identities.contains(identity), repository.store.networkRevision(for: identity.id) == networkRevision else { throw CancellationError() }
    }
    private func filter(_ posts: [Post]) throws -> [Post] {
        let rules = try repository.store.preferences(for: identity.id).blacklist.components(separatedBy: .newlines)
        return posts.filter { BlacklistMatcher.deniers(for: $0, rules: rules).isEmpty }
    }
    private func step<Value: Sendable>(_ work: @MainActor () async throws -> Value) async throws -> Value {
        try check()
        let began = ContinuousClock.now
        let result: Result<Value, Error>
        do { result = .success(try await work()) } catch { result = .failure(error) }
        try check()
        let remaining = minimumStep - began.duration(to: .now)
        if remaining > .zero { try await Task.sleep(for: remaining) }
        try check()
        return try result.get()
    }
}
