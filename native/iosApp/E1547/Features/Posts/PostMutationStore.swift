import Foundation
import Observation

struct PostOperationFailure: Equatable { let postID: Int64; let error: NativeAPIError }

@MainActor protocol PostWriting {
    func setFavorite(id: Int64, favorite: Bool) async throws
    func vote(id: Int64, score: Int, noUnvote: Bool) async throws
    func edit(id: Int64, fields: [PostEditField]) async throws
    func post(id: Int64) async throws -> Post
}

/// One store per API session reconciles list, detail and thumbnail state. Closing
/// an identity invalidates all late completions, including noncooperative mocks.
@MainActor @Observable final class PostMutationStore {
    private(set) var posts: [Int64: Post] = [:]
    private(set) var busy: Set<Int64> = []
    private(set) var errors: [Int64: NativeAPIError] = [:]
    private(set) var latestFailure: PostOperationFailure?
    private(set) var favoriteRevision = UUID()
    private(set) var revision = UUID()
    private var active = true
    private var versions: [Int64: UUID] = [:]
    private var idleWaiters: [UUID: (postID: Int64, continuation: CheckedContinuation<Void, Error>)] = [:]

    func ingest(_ values: [Post], observedRevision: UUID? = nil) {
        guard active else { return }
        for post in values where !busy.contains(post.id) {
            if let observedRevision, observedRevision != revision, posts[post.id] != nil { continue }
            posts[post.id] = preservingFavoriteDisplay(post)
        }
    }
    func close() {
        active = false; posts = [:]; errors = [:]; latestFailure = nil; busy = []; versions = [:]
        let waiters = idleWaiters.values; idleWaiters = [:]
        for waiter in waiters { waiter.continuation.resume(throwing: CancellationError()) }
    }
    func incrementCommentCount(id: Int64) {
        guard active, var post = posts[id] else { return }
        post.commentCount += 1; posts[id] = post; revision = UUID()
    }
    func clearError(id: Int64) {
        errors[id] = nil
        if latestFailure?.postID == id { latestFailure = nil }
    }

    /// Durable queue writes have their own transport. Re-read canonical state
    /// after foreground writers settle instead of merging a competing snapshot.
    @discardableResult func reconcileAfterWrites(id: Int64, api: any PostServing) async -> Bool {
        do {
            while active {
                try await waitUntilIdle(id: id)
                try Task.checkCancellation()
                guard active else { return false }
                let observed = revision
                let canonical = try await api.post(id: id)
                try Task.checkCancellation()
                guard active else { return false }
                guard !busy.contains(id), revision == observed else { continue }
                guard canonical.favoriteStateKnown else { return false }
                posts[id] = canonical
                revision = UUID(); favoriteRevision = UUID()
                return true
            }
        } catch { return false }
        return false
    }

    private func waitUntilIdle(id: Int64) async throws {
        try Task.checkCancellation()
        guard active else { throw CancellationError() }
        guard busy.contains(id) else { return }
        let token = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                guard active, !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
                guard busy.contains(id) else { continuation.resume(); return }
                idleWaiters[token] = (id, continuation)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.idleWaiters.removeValue(forKey: token)?.continuation.resume(throwing: CancellationError())
            }
        }
    }
    private func becameIdle(id: Int64) {
        let tokens = idleWaiters.filter { $0.value.postID == id }.map(\.key)
        for token in tokens { idleWaiters.removeValue(forKey: token)?.continuation.resume() }
    }

    @discardableResult func favorite(id: Int64, api: any PostWriting, upvote: Bool) async -> Bool {
        guard let previous = posts[id], active, !busy.contains(id) else { return false }
        let adding = !previous.favorited
        var next = previous
        next.favorited = adding; next.favoriteStateKnown = true; next.favoriteCount += adding ? 1 : -1
        let succeeded = await mutate(id: id, optimistic: next) { try await api.setFavorite(id: id, favorite: adding) }
        guard succeeded, active else { return false }
        favoriteRevision = UUID()
        if adding && upvote {
            // A vote is a separate best-effort write. Its rollback cannot undo
            // an already accepted favorite or report that favorite as failed.
            _ = await vote(id: id, score: 1, noUnvote: true, api: api, reportFailure: false)
        }
        return true
    }
    @discardableResult func vote(id: Int64, score: Int, noUnvote: Bool = false,
                                api: any PostWriting, reportFailure: Bool = true) async -> Bool {
        guard let previous = posts[id], [-1, 1].contains(score) else { return false }
        return await mutate(id: id, optimistic: previous.voting(score: score, noUnvote: noUnvote), reportFailure: reportFailure) {
            try await api.vote(id: id, score: score, noUnvote: noUnvote)
        }
    }
    func save(_ edit: PostEdit, api: any PostWriting) async -> Bool {
        guard active else { return false }
        guard !edit.fields.isEmpty else { return true }
        let id = edit.original.id
        if posts[id] == nil { ingest([edit.original]) }
        let success = await mutate(id: id, optimistic: edit.applying(to: posts[id] ?? edit.original)) {
            try await api.edit(id: id, fields: edit.fields)
        }
        guard success, active else { return false }
        let version = versions[id], observedRevision = revision
        // Reconcile canonical tag categories without losing a newer edit/vote.
        if let refreshed = try? await api.post(id: id), active, versions[id] == version, revision == observedRevision, !busy.contains(id) {
            posts[id] = preservingFavoriteDisplay(refreshed)
        }
        return true
    }
    private func preservingFavoriteDisplay(_ incoming: Post) -> Post {
        guard !incoming.favoriteStateKnown, let previous = posts[incoming.id], previous.favoriteStateKnown else { return incoming }
        var value = incoming
        // Missing wire state must not erase an already displayed/accepted value.
        // NativeAPI returns the raw response separately; reconciliation guards
        // that fresh marker rather than treating this retained display as proof.
        value.favorited = previous.favorited; value.favoriteStateKnown = previous.favoriteStateKnown
        return value
    }
    private func mutate(id: Int64, optimistic: Post, reportFailure: Bool = true,
                        operation: () async throws -> Void) async -> Bool {
        guard active, !busy.contains(id), let previous = posts[id] else { return false }
        let version = UUID(); versions[id] = version; revision = UUID()
        busy.insert(id); clearError(id: id); posts[id] = optimistic
        defer {
            if versions[id] == version {
                busy.remove(id)
                // A read can start while this write is pending and return only
                // after it finishes. Fence that response as well as older reads.
                revision = UUID()
                becameIdle(id: id)
            }
        }
        do {
            try await operation()
            guard active, versions[id] == version else { return false }
            return true
        } catch {
            guard active, versions[id] == version else { return false }
            var restored = posts[id] ?? previous
            // Restore this write's fields, retaining independently accepted
            // updates such as a newly created comment's count.
            if optimistic.favorited != previous.favorited { restored.favorited = previous.favorited }
            if optimistic.favoriteStateKnown != previous.favoriteStateKnown { restored.favoriteStateKnown = previous.favoriteStateKnown }
            if optimistic.favoriteCount != previous.favoriteCount { restored.favoriteCount = previous.favoriteCount }
            if optimistic.vote != previous.vote { restored.vote = previous.vote }
            if optimistic.score != previous.score { restored.score = previous.score }
            if optimistic.tags != previous.tags { restored.tags = previous.tags }
            if optimistic.rating != previous.rating { restored.rating = previous.rating }
            if optimistic.description != previous.description { restored.description = previous.description }
            if optimistic.sources != previous.sources { restored.sources = previous.sources }
            if optimistic.parentID != previous.parentID { restored.parentID = previous.parentID }
            posts[id] = restored
            if reportFailure, !(error is CancellationError) {
                let failure = error as? NativeAPIError ?? .transport
                errors[id] = failure; latestFailure = PostOperationFailure(postID: id, error: failure)
            }
            return false
        }
    }
}
