import Foundation

struct PostEditField: Sendable, Equatable { let name: String; let value: String? }

struct PostEdit: Sendable, Equatable {
    let original: Post
    var tags: [String]
    var rating: String
    var description: String
    var parentID: Int64?
    var sources: [String]
    var reason = ""

    init(post: Post) {
        original = post; tags = post.orderedTags; rating = post.rating
        description = post.description; parentID = post.parentID; sources = post.sources
    }
    var fields: [PostEditField] {
        var fields: [PostEditField] = []
        let oldTags = original.orderedTags
        let tagDiff = oldTags.filter { !tags.contains($0) }.map { "-" + $0 } + tags.filter { !oldTags.contains($0) }
        if !tagDiff.isEmpty { fields.append(.init(name: "post[tag_string_diff]", value: tagDiff.joined(separator: " "))) }
        let sourceDiff = original.sources.filter { !sources.contains($0) }.map { "-" + $0 } + sources.filter { !original.sources.contains($0) }
        if !sourceDiff.isEmpty { fields.append(.init(name: "post[source_diff]", value: sourceDiff.joined(separator: "\n"))) }
        if parentID != original.parentID { fields.append(.init(name: "post[parent_id]", value: parentID.map(String.init))) }
        if description != original.description { fields.append(.init(name: "post[description]", value: description)) }
        if rating != original.rating { fields.append(.init(name: "post[rating]", value: rating)) }
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if !fields.isEmpty, !trimmedReason.isEmpty { fields.append(.init(name: "post[edit_reason]", value: trimmedReason)) }
        return fields
    }
    func applying(to post: Post) -> Post {
        var result = post
        let previous = Set(post.tags.values.flatMap { $0 })
        result.tags = post.tags.mapValues { $0.filter(tags.contains) }
        result.tags["general", default: []].append(contentsOf: tags.filter { !previous.contains($0) })
        result.rating = rating; result.description = description
        result.parentID = parentID; result.sources = sources
        return result
    }
}

extension Post {
    /// Stable API category order, followed by any future categories.
    var orderedTags: [String] {
        let categories = ["general", "species", "character", "copyright", "artist", "invalid", "lore", "meta"]
        return (categories + tags.keys.filter { !categories.contains($0) }.sorted()).flatMap { tags[$0] ?? [] }
    }
    func voting(score target: Int, noUnvote: Bool) -> Post {
        var result = self
        let current = vote ?? 0
        let next = current == target ? (noUnvote ? current : 0) : target
        result.score += next - current; result.vote = next
        return result
    }
}
