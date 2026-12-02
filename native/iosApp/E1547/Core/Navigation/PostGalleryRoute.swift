import SwiftUI

/// One stable navigation entry owns a gallery; swiping changes model selection
/// without changing the route's identity or pushing another destination.
struct PostGalleryRoute: Hashable {
    let id = UUID()
    let initialPostID: Int64
    let model: PostsModel
    // Value-based destinations are built by the stack, outside the originating
    // list's environment. Carry its query editor with this gallery entry.
    var queryEditing: PostQueryEditing? = nil
    /// The opening grid's tiles are this push's zoom sources.
    var zoomNamespace: Namespace.ID? = nil

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
