import Foundation

/// Native immutable AST; collection names preserve the canonical DText node shape.
struct DTextNode: Equatable, Sendable {
    let type: String
    var attributes: [String: String] = [:]
    var numbers: [String: Int] = [:]
    var flags: [String: Bool] = [:]
    var collections: [String: [DTextNode]] = [:]
    var children: [DTextNode] { collections["children"] ?? [] }
    var content: String { attributes["content"] ?? "" }

    var canonicalJSONObject: [String: Any] {
        var object: [String: Any] = ["type": type]
        attributes.forEach { object[$0.key] = $0.value }
        numbers.forEach { object[$0.key] = $0.value }
        flags.forEach { object[$0.key] = $0.value }
        collections.forEach { object[$0.key] = $0.value.map(\.canonicalJSONObject) }
        return object
    }
}

struct DTextDocument: Equatable, Sendable {
    let children: [DTextNode]
    var canonicalJSONObject: [String: Any] {
        DTextNode(type: "document", collections: ["children": children]).canonicalJSONObject
    }
    func canonicalJSONData() throws -> Data {
        try JSONSerialization.data(withJSONObject: canonicalJSONObject, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}
