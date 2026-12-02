import SwiftUI
import Observation

@MainActor protocol CommunityAvatarServing {
    func users(page: Int, limit: Int, query: [String: String]) async throws -> [NativeUser]
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage
}
extension NativeAPI: CommunityAvatarServing {}

enum CommunityAvatarState: Equatable {
    case loading
    case none
    case image(URL)
}

/// The reference's batched author avatars (cdce9778, c201a5ea): one user lookup and one avatar
/// post lookup per loaded page, cached by id for the screen's session.
@MainActor @Observable final class CommunityAvatars {
    /// e621's page maximum, as in the other id lookups.
    static let batchLimit = 320
    let owner: UUID
    private(set) var users: [Int64: NativeUser] = [:]
    private(set) var posts: [Int64: Post] = [:]
    /// Ids whose batch answered; an id missing from the answer has no avatar.
    private(set) var settledUsers: Set<Int64> = []
    private(set) var settledPosts: Set<Int64> = []
    @ObservationIgnored private let service: any CommunityAvatarServing
    @ObservationIgnored private var requestedUsers: Set<Int64> = []
    @ObservationIgnored private var requestedPosts: Set<Int64> = []
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var cancelled = false

    init(service: any CommunityAvatarServing, owner: UUID) { self.service = service; self.owner = owner }

    /// Asks for the authors and avatar posts not yet known or in flight. A failed batch is asked
    /// again by a later call, such as the next page or a refresh.
    func load(_ creatorIDs: [Int64]) {
        guard !cancelled else { return }
        var seenUsers = requestedUsers, seenPosts = requestedPosts
        let ids = creatorIDs.filter { seenUsers.insert($0).inserted }
        let retried = creatorIDs.compactMap { users[$0]?.avatarID }.filter { seenPosts.insert($0).inserted }
        guard !ids.isEmpty || !retried.isEmpty else { return }
        requestedUsers.formUnion(ids); requestedPosts.formUnion(retried)
        tasks.append(Task { [weak self] in
            for chunk in retried.chunked(Self.batchLimit) {
                guard let self, !self.cancelled else { return }
                await self.loadPosts(chunk)
            }
            for chunk in ids.chunked(Self.batchLimit) {
                guard let self, !self.cancelled else { return }
                await self.loadUsers(chunk)
            }
        })
    }

    func state(for userID: Int64, blacklist: String) -> CommunityAvatarState {
        guard let user = users[userID] else { return settledUsers.contains(userID) ? .none : .loading }
        guard let avatarID = user.avatarID else { return .none }
        guard let post = posts[avatarID] else { return settledPosts.contains(avatarID) ? .none : .loading }
        // As the profile avatar: never a deleted or blacklisted post.
        guard !post.isDeleted, BlacklistMatcher.deniers(for: post, rules: blacklist.components(separatedBy: .newlines)).isEmpty,
              let url = AccountSession.avatarURL(post: post, profile: AccountProfile(id: user.id, name: user.name, avatarID: avatarID,
                  hasCroppedAvatar: user.hasCroppedAvatar, blacklist: nil, pageSize: nil, level: nil, levelName: nil))
        else { return .none }
        return .image(url)
    }

    func waitForLoading() async {
        while !tasks.isEmpty {
            let pending = tasks; tasks = []
            for task in pending { await task.value }
        }
    }

    func cancel() { cancelled = true; tasks.forEach { $0.cancel() }; tasks = [] }

    private func loadUsers(_ ids: [Int64]) async {
        let found: [NativeUser]
        do {
            found = try await service.users(page: 1, limit: ids.count, query: ["search[id]": ids.map(String.init).joined(separator: ",")])
            try Task.checkCancellation()
        } catch {
            guard !cancelled else { return }
            requestedUsers.subtract(ids)
            #if DEBUG
            print("[CommunityAvatars] users_failed: requested=\(ids.count) error=\(error)")
            #endif
            return
        }
        guard !cancelled else { return }
        let wanted = Set(ids)
        for user in found where wanted.contains(user.id) { users[user.id] = user }
        settledUsers.formUnion(ids)
        var seen = requestedPosts
        let avatarIDs = found.filter { wanted.contains($0.id) }.compactMap(\.avatarID).filter { seen.insert($0).inserted }
        #if DEBUG
        print("[CommunityAvatars] users_loaded: requested=\(ids.count) found=\(found.count) avatars=\(avatarIDs.count)")
        #endif
        guard !avatarIDs.isEmpty else { return }
        requestedPosts.formUnion(avatarIDs)
        for chunk in avatarIDs.chunked(Self.batchLimit) { await loadPosts(chunk) }
    }

    private func loadPosts(_ ids: [Int64]) async {
        guard !cancelled else { return }
        do {
            // `status:any` keeps deleted and flagged avatar posts, as the reference's hidden id lookup does.
            let found = try await service.posts(page: 1, limit: ids.count, query: ["tags": PoolCovers.query(ids)]).posts
            try Task.checkCancellation()
            guard !cancelled else { return }
            let wanted = Set(ids)
            for post in found where wanted.contains(post.id) { posts[post.id] = post }
            settledPosts.formUnion(ids)
            #if DEBUG
            print("[CommunityAvatars] posts_loaded: requested=\(ids.count) found=\(found.count)")
            #endif
        } catch {
            guard !cancelled else { return }
            requestedPosts.subtract(ids)
            #if DEBUG
            print("[CommunityAvatars] posts_failed: requested=\(ids.count) error=\(error)")
            #endif
        }
    }
}

private extension Array {
    func chunked(_ size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

/// An author's avatar before their name. It is decorative: the name beside it is what VoiceOver reads.
struct CommunityAvatar: View {
    let name: String
    let state: CommunityAvatarState
    let cache: MediaCacheService?
    @ScaledMetric(relativeTo: .body) private var size = 24.0

    static func initial(_ name: String) -> String {
        name.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "?"
    }

    var body: some View {
        ZStack {
            Circle().fill(.secondary.opacity(0.18))
            Text(Self.initial(name)).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.secondary)
            if case .image(let url) = state, let cache {
                cache.image(url).resizable().cancelOnDisappear(true).aspectRatio(contentMode: .fill)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}
