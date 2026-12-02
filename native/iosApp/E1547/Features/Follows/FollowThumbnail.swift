import Foundation
import SwiftData

/// The preview can belong to an older post than latestPostID. Keep its policy
/// source alongside the legacy URL without changing historical model layouts.
@Model final class FollowThumbnailRecord {
    @Attribute(.unique) var followID: UUID
    var identityID: UUID
    var postID: Int64
    var url: String
    init(followID: UUID, identityID: UUID, postID: Int64, url: String) {
        self.followID = followID; self.identityID = identityID; self.postID = postID; self.url = url
    }
}
enum NativeSchemaV5: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(5, 0, 0) }
    static var models: [any PersistentModel.Type] { NativeSchemaV4.models + [FollowThumbnailRecord.self] }
}

@MainActor enum FollowThumbnailStorage {
    static func update(record: SavedExpressionRecord, post: Post, in context: ModelContext) throws {
        guard let url = post.sampleURL ?? post.previewURL, !post.isDeleted else { return }
        let followID = record.id
        let row = try context.fetch(FetchDescriptor<FollowThumbnailRecord>(predicate: #Predicate { $0.followID == followID })).first
            ?? FollowThumbnailRecord(followID: followID, identityID: record.identityID, postID: post.id, url: url.absoluteString)
        row.postID = post.id; row.url = url.absoluteString; context.insert(row)
    }
    static func remove(followID: UUID, in context: ModelContext) throws {
        for row in try context.fetch(FetchDescriptor<FollowThumbnailRecord>(predicate: #Predicate { $0.followID == followID })) { context.delete(row) }
    }
}
