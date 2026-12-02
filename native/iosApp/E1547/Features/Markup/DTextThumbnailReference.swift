import Foundation

/// A renderer supplies policy-checked media for this reference. IDs stay strings
/// so parsing does not truncate values outside a platform integer's range.
struct DTextThumbnailReference: Equatable, Hashable, Sendable {
    let id: String
    let href: String
}

enum DTextThumbnailReferences {
    static func visible(in nodes: [DTextNode], path: String, revealed: Set<String>) -> [DTextThumbnailReference] {
        nodes.enumerated().flatMap { index, node -> [DTextThumbnailReference] in
            let key = "/\(path)/inline\(index)"
            if node.type == "inline_spoiler" && !revealed.contains(key) { return [] }
            if node.type == "link", node.attributes["idType"] == "thumb",
               let id = node.attributes["id"], let href = node.attributes["href"] {
                return [DTextThumbnailReference(id: id, href: href)]
            }
            return visible(in: node.children, path: key, revealed: revealed)
        }
    }
}
