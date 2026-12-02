import Foundation
import SwiftData
import SwiftUI

enum NativeTaskAction: String, Codable, Sendable { case favorite, unfavorite, download
    var title: LocalizedStringKey { LocalizedStringKey("tasks.action." + rawValue) }
    /// Download is its own lane; favorite and unfavorite share one lane per post.
    func lane(postID: Int64) -> NativeTaskLane { NativeTaskLane(postID: postID, download: self == .download) }
}
struct NativeTaskLane: Hashable { let postID: Int64; let download: Bool }
enum NativeTaskStatus: String, Codable, Sendable {
    case pending, running, saving, paused, completed, failed, cancelled
    var terminal: Bool { self == .completed || self == .failed || self == .cancelled }
    var cancellable: Bool { self == .pending || self == .running || self == .paused }
    var title: LocalizedStringKey { LocalizedStringKey("tasks.status." + rawValue) }
}
enum NativeTaskError: String, Error, Codable, Sendable {
    case photosDenied, unsupportedMedia, diskFull, missingFile, blocked, network, authentication, challenge, forbidden, rateLimited, accountChanged, unknownWrite, unknownPhotoSave, restored, storage, cancelled
    var message: LocalizedStringKey { LocalizedStringKey("tasks.error." + rawValue) }
    static func classify(_ error: Error) -> Self {
        if let value = error as? Self { return value }
        if error is CancellationError { return .cancelled }
        if let value = error as? NativeAPIError {
            switch value {
            case .authentication: return .authentication
            case .challenge: return .challenge
            case .rateLimited, .http(status: 429): return .rateLimited
            case .http(status: 403): return .forbidden
            case .http(status: 404), .invalidPayload, .validation: return .missingFile
            case .storage: return .storage
            default: return .network
            }
        }
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError { return .diskFull }
        return ns.domain == NSURLErrorDomain ? .network : .storage
    }
}

@Model final class NativeTaskRecord {
    @Attribute(.unique) var id: UUID
    var identityID: UUID
    var ownerHost: String
    var ownerUsername: String?
    var postID: Int64
    var action: String
    var status: String
    var fileURL: String?
    var previewURL: String?
    var filename: String
    var fileExtension: String
    var upvote: Bool
    var createdAt: Date
    var startedAt: Date?
    var finishedAt: Date?
    var updatedAt: Date
    var errorCode: String?
    var attempt: UUID?
    var requiresReconciliation: Bool
    var allowsReplay: Bool
    var localFile: String?
    init(post: Post, action: NativeTaskAction, identity: Identity, upvote: Bool) {
        id = UUID(); identityID = identity.id; ownerHost = identity.host; ownerUsername = identity.username
        postID = post.id; self.action = action.rawValue; status = NativeTaskStatus.pending.rawValue
        fileURL = post.fileURL?.absoluteString; previewURL = post.previewURL?.absoluteString
        filename = PostDownloadName.filename(for: post); fileExtension = post.fileExtension
        let now = Date.now
        self.upvote = upvote; createdAt = now; updatedAt = now; requiresReconciliation = false; allowsReplay = false
    }
}
struct NativeQueuedTask: Identifiable, Sendable {
    let id: UUID
    let owner: Identity
    let postID: Int64
    let action: NativeTaskAction
    let status: NativeTaskStatus
    let fileURL: URL?
    let filename: String
    let fileExtension: String
    let upvote: Bool
    let createdAt: Date
    let finishedAt: Date?
    let error: NativeTaskError?
    let attempt: UUID?
    var requiresReconciliation: Bool
    var allowsReplay: Bool
    let localFile: URL?
}
enum PostDownloadName {
    static func filename(for post: Post) -> String {
        let artists = ArtistTags.filter(post.tags["artist"] ?? [])
        let file = "\(post.id).\(post.fileExtension)"
        guard !artists.isEmpty else { return file }
        // A file name component is capped at 255 UTF-8 bytes.
        let named = artists.joined(separator: ", ") + " - " + file
        return named.utf8.count > 255 ? file : named
    }
}
enum NativeSchemaV7: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(7, 0, 0) }
    static var models: [any PersistentModel.Type] { NativeSchemaV6.models + [NativeTaskRecord.self] }
}
