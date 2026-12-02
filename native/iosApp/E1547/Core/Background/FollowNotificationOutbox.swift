import Foundation
import SwiftData

@Model final class FollowNotificationOutboxRecord {
    @Attribute(.unique) var id: UUID
    var identityID: UUID
    var followID: UUID
    var ownerHost: String
    var ownerUsername: String?
    var expression: String
    var title: String?
    var latestPostID: Int64?
    var delta: Int
    var thumbnail: Data?
    var createdAt: Date
    var attempted: Bool
    init(event: FollowSyncEvent, owner: Identity) throws {
        id = UUID(); identityID = owner.id; followID = event.after.id
        ownerHost = owner.host; ownerUsername = owner.username
        expression = event.after.expression; title = event.after.title
        latestPostID = event.after.latestPostID; delta = event.newCount
        thumbnail = try event.thumbnailPost.map { try JSONEncoder().encode(Self.projection($0)) }
        createdAt = .now; attempted = false
    }
    static func projection(_ post: Post) -> Post {
        var value = Post(id: post.id, previewURL: post.previewURL, fileURL: nil, mediaVariants: [])
        value.sampleURL = post.sampleURL; value.width = post.width; value.height = post.height
        value.fileExtension = post.fileExtension; value.fileSize = post.fileSize
        value.tags = post.tags; value.uploaderID = post.uploaderID; value.uploaderName = post.uploaderName
        value.score = post.score; value.isDeleted = post.isDeleted; value.rating = post.rating
        value.favoriteCount = post.favoriteCount; value.favorited = post.favorited; value.poolIDs = post.poolIDs
        return value
    }
}

struct PendingFollowNotification: Identifiable, Sendable {
    let id: UUID
    let owner: Identity
    let followID: UUID
    let expression: String
    let title: String?
    let latestPostID: Int64?
    let delta: Int
    let thumbnail: Post?
    let attempted: Bool
    var displayName: String { title ?? expression.replacingOccurrences(of: "_", with: " ") }
    var payload: FollowNotificationIntent {
        FollowNotificationIntent(identityID: owner.id, followID: followID, expression: expression, postID: delta == 1 ? latestPostID : nil)
    }
}

enum NativeSchemaV6: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(6, 0, 0) }
    static var models: [any PersistentModel.Type] { NativeSchemaV5.models + [FollowNotificationOutboxRecord.self] }
}

@MainActor final class FollowNotificationOutbox {
    let store: IdentityStore
    init(store: IdentityStore) { self.store = store }
    func pending(identityID: UUID) throws -> [PendingFollowNotification] {
        let context = ModelContext(store.persistence)
        return try context.fetch(FetchDescriptor<FollowNotificationOutboxRecord>(predicate: #Predicate { $0.identityID == identityID }, sortBy: [SortDescriptor(\.createdAt)]))
            .map(Self.value)
    }
    func contains(_ value: PendingFollowNotification) throws -> Bool {
        let context = ModelContext(store.persistence)
        guard let row = try row(value.id, identityID: value.owner.id, in: context) else { return false }
        return row.delta == value.delta && row.latestPostID == value.latestPostID && row.expression == value.expression && row.ownerHost == value.owner.host && row.ownerUsername == value.owner.username
    }
    func markAttempted(_ value: PendingFollowNotification) throws {
        let context = ModelContext(store.persistence)
        guard let row = try row(value.id, identityID: value.owner.id, in: context), row.delta == value.delta, row.latestPostID == value.latestPostID else { throw CancellationError() }
        row.attempted = true; try context.save()
    }
    func acknowledge(_ value: PendingFollowNotification) throws {
        let context = ModelContext(store.persistence)
        if let row = try row(value.id, identityID: value.owner.id, in: context) { context.delete(row); try context.save() }
    }
    func discard(identityID: UUID) throws {
        let context = ModelContext(store.persistence)
        for row in try context.fetch(FetchDescriptor<FollowNotificationOutboxRecord>(predicate: #Predicate { $0.identityID == identityID })) { context.delete(row) }
        try context.save()
    }
    /// Called before the same ModelContext save that advances latest/unseen.
    static func enqueue(_ event: FollowSyncEvent, owner: Identity, in context: ModelContext) throws {
        guard event.before.kind == .notify, event.after.kind == .notify, event.newCount > 0 else { return }
        let identityID = owner.id, followID = event.after.id
        let rows = try context.fetch(FetchDescriptor<FollowNotificationOutboxRecord>(predicate: #Predicate { $0.identityID == identityID && $0.followID == followID && !$0.attempted }))
        if let row = rows.first(where: { $0.expression == event.after.expression && $0.ownerHost == owner.host && $0.ownerUsername == owner.username }) {
            // Only unsent events coalesce. An attempted event keeps its immutable
            // receipt token, so a later delta cannot be mistaken for that receipt.
            row.delta += event.newCount; row.latestPostID = event.after.latestPostID; row.title = event.after.title
            if let post = event.thumbnailPost { row.thumbnail = try JSONEncoder().encode(FollowNotificationOutboxRecord.projection(post)) }
        } else { context.insert(try FollowNotificationOutboxRecord(event: event, owner: owner)) }
    }
    static func remove(followID: UUID, identityID: UUID, in context: ModelContext) throws {
        for row in try context.fetch(FetchDescriptor<FollowNotificationOutboxRecord>(predicate: #Predicate { $0.identityID == identityID && $0.followID == followID })) { context.delete(row) }
    }
    private func row(_ id: UUID, identityID: UUID, in context: ModelContext) throws -> FollowNotificationOutboxRecord? {
        try context.fetch(FetchDescriptor<FollowNotificationOutboxRecord>(predicate: #Predicate { $0.id == id && $0.identityID == identityID })).first
    }
    private static func value(_ row: FollowNotificationOutboxRecord) -> PendingFollowNotification {
        PendingFollowNotification(id: row.id, owner: Identity(id: row.identityID, host: row.ownerHost, username: row.ownerUsername), followID: row.followID,
            expression: row.expression, title: row.title, latestPostID: row.latestPostID, delta: row.delta,
            thumbnail: row.thumbnail.flatMap { try? JSONDecoder().decode(Post.self, from: $0) }, attempted: row.attempted)
    }
}
