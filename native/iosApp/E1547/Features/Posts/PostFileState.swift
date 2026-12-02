import SwiftUI

/// Why a post shows an icon instead of its image, as the reference's post file icons (ca238f02).
enum PostFileState: Equatable {
    case deleted
    /// The file is withheld from a signed-out session.
    case locked
    case unavailable
    case unsupported

    static func of(_ post: Post, signedOut: Bool) -> PostFileState? {
        if post.isDeleted { return .deleted }
        if post.fileURL == nil || (post.sampleURL ?? post.previewURL) == nil { return signedOut ? .locked : .unavailable }
        if post.fileExtension.lowercased() == "swf" { return .unsupported }
        return nil
    }

    /// Posts withheld from guests are locked behind signing in.
    @MainActor static func of(_ post: Post, session: AccountSession) -> PostFileState? {
        of(post, signedOut: session.identity?.username == nil)
    }

    var symbol: String {
        switch self {
        case .deleted: "trash"
        case .locked: "lock"
        case .unavailable: "photo.badge.exclamationmark"
        case .unsupported: "arrow.up.forward.square"
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .deleted: "post.deleted"
        case .locked: "post.locked"
        case .unavailable: "post.unavailable"
        case .unsupported: "post.unsupported"
        }
    }
}
