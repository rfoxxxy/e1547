import Foundation

extension SavedExpression {
    var displayName: String { title ?? expression.replacingOccurrences(of: "_", with: " ") }
    var isSingle: Bool { !expression.contains(" ") && !expression.contains(":") }
    var poolID: Int64? {
        guard expression.hasPrefix("pool:"), !expression.contains(" "), let id = Int64(expression.dropFirst(5)), id > 0 else { return nil }
        return id
    }
    func isDue(at now: Date) -> Bool {
        if kind == .bookmark { return updatedAt == nil }
        return updatedAt.map { now.timeIntervalSince($0) > 3600 } ?? true
    }
}

struct FollowUpdate: Sendable {
    let latest: Int64?
    let unseen: Int?
    let thumbnail: String?
    let updatedAt: Date?
    let thumbnailPost: Post?
}

enum FollowLogic {
    static func updated(_ current: SavedExpression, posts: [Post], now: Date) -> FollowUpdate {
        var ids = Set<Int64>()
        let posts = posts.sorted { $0.id > $1.id }.filter { ids.insert($0.id).inserted }
        let newest = posts.first
        let thumbnailPost = posts.first { !$0.isDeleted && ($0.sampleURL ?? $0.previewURL) != nil }
        var latest = current.latestPostID, unseen = current.unseenCount
        if let newest {
            if let previous = latest { unseen = (unseen ?? 0) + posts.filter { $0.id > previous }.count }
            else { unseen = 0 }
            latest = max(latest ?? newest.id, newest.id)
        }
        let stamp = current.updatedAt.map { now.timeIntervalSince($0) > 600 } ?? true
        return FollowUpdate(latest: latest, unseen: unseen,
                            thumbnail: thumbnailPost.flatMap { $0.sampleURL ?? $0.previewURL }?.absoluteString ?? current.thumbnail,
                            updatedAt: stamp ? now : current.updatedAt, thumbnailPost: thumbnailPost)
    }
    static func timelineGroups(_ values: [SavedExpression]) -> [[String]] {
        let tags = values.filter { $0.kind != .bookmark && $0.isSingle }.map(\.expression)
        guard !tags.isEmpty else { return [] }
        let groups = (tags.count + 39) / 40
        let size = (tags.count + groups - 1) / groups
        return stride(from: 0, to: tags.count, by: size).map { Array(tags[$0..<min($0 + size, tags.count)]) }
    }
}

struct FollowSyncEvent: Sendable {
    let before: SavedExpression
    let after: SavedExpression
    let thumbnailPost: Post?
    var newCount: Int { max(0, (after.unseenCount ?? 0) - (before.unseenCount ?? 0)) }
}
