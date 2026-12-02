import Foundation

/// The reference's metatag tables (`lib/tag/data/meta.dart`), copied verbatim.
enum Metatags {
    static let tagCategoryNames = [
        "general", "artist", "contributor", "copyright", "character", "species", "invalid", "meta", "lore",
    ]
    static let names = [
        "md5", "order", "limit", "child", "randseed", "ratinglocked", "notelocked", "statuslocked",
        "id", "filetype", "type", "rating", "description", "parent", "user", "user_id",
        "approver", "flagger", "deletedby", "delreason", "source", "status", "pool", "set",
        "search", "fav", "favoritedby", "note", "locked", "upvote", "votedup", "upvoted",
        "voteup", "downvote", "voteddown", "downvoted", "votedown", "voted", "vote", "width",
        "height", "mpixels", "ratio", "filesize", "duration", "score", "favcount", "date",
        "age", "change", "tagcount", "commenter", "comm", "noter", "noteupdater", "flagreason",
        "flagnote", "flaggedby", "gentags", "arttags", "conttags", "copytags", "chartags", "spectags",
        "invtags", "metatags", "lortags", "comment_count", "hassource", "hasdescription", "isparent", "ischild",
        "hasparent", "haschild", "haschildren", "inpool", "pending_replacements", "artverified",
    ]
    static let orderValues = [
        "random", "hot", "general_tags", "general_tags_asc", "artist_tags", "artist_tags_asc",
        "contributor_tags", "contributor_tags_asc", "copyright_tags", "copyright_tags_asc", "character_tags", "character_tags_asc",
        "species_tags", "species_tags_asc", "invalid_tags", "invalid_tags_asc", "meta_tags", "meta_tags_asc",
        "lore_tags", "lore_tags_asc", "id", "id_desc", "score", "score_asc",
        "md5", "md5_asc", "favcount", "favcount_asc", "note", "note_asc",
        "mpixels", "mpixels_asc", "filesize", "filesize_asc", "tagcount", "tagcount_asc",
        "change", "change_asc", "duration", "duration_asc", "created", "created_asc",
        "updated", "updated_asc", "comment", "comment_asc", "comment_bumped", "comment_bumped_asc",
        "deleted", "deleted_asc", "flagged", "flagged_asc", "comment_count", "comment_count_asc",
        "portrait", "landscape",
    ]
    static let fileTypeValues = ["jpg", "png", "gif", "swf", "webm", "mp4", "webp"]
    static let staticValues: [String: [String]] = [
        "order": orderValues,
        "status": ["any", "deleted", "active", "pending", "flagged", "modqueue"],
        "rating": ["safe", "questionable", "explicit"],
        "locked": ["rating", "note", "status"],
        "child": ["any", "none"],
        "parent": ["any", "none"],
        "filetype": fileTypeValues,
        "type": fileTypeValues,
    ]
    static let fileTypeAliases = ["flash": "swf"]
    static let userNames: Set<String> = [
        "user", "approver", "commenter", "comm", "noter", "noteupdater", "fav", "favoritedby",
        "flagger", "flaggedby", "deleter", "deletedby", "upvote", "downvote",
    ]
    static let suggestionLimit = 10
    static let minLength = 3
}

/// A search completion. `name` excludes the `-`/`~` prefix, which completion
/// keeps from the typed token. An incomplete suggestion (a metatag name) leaves
/// the cursor in the term for its value.
struct TagSuggestion: Identifiable, Sendable, Equatable {
    let name: String
    var category: Int?
    var count: Int?
    var complete = true
    var id: String { name }
}

@MainActor protocol MetatagSearchServing: PoolServing {
    func autocomplete(_ search: String) async throws -> [PostTag]
    func users(page: Int, limit: Int, query: [String: String]) async throws -> [NativeUser]
}
extension NativeAPI: MetatagSearchServing {}

/// The reference's `suggestTerm` for a search without a fixed category.
enum MetatagSuggestions {
    /// Splits a typed term into a known metatag and its value; `term` may carry `-`/`~` operators.
    static func split(_ term: String) -> (metatag: String?, value: String) {
        let rest = String(term.drop { $0 == "-" || $0 == "~" })
        if let colon = rest.firstIndex(of: ":"), colon > rest.startIndex {
            let name = rest[..<colon].lowercased()
            if Metatags.names.contains(name) || Metatags.userNames.contains(name) || Metatags.tagCategoryNames.contains(name) {
                return (name, String(rest[rest.index(after: colon)...]))
            }
        }
        return (nil, rest)
    }

    static func staticMatches(_ metatag: String, _ value: String) -> [String] {
        guard let options = Metatags.staticValues[metatag] else { return [] }
        var typed = value.trimmingCharacters(in: .whitespaces).lowercased()
        if metatag == "filetype" || metatag == "type" { typed = Metatags.fileTypeAliases[typed] ?? typed }
        return Array(options.filter { typed.isEmpty || $0.hasPrefix(typed) }.map { "\(metatag):\($0)" }.sorted()
            .prefix(Metatags.suggestionLimit))
    }

    static func nameMatches(_ typed: String) -> [String] {
        let value = typed.trimmingCharacters(in: .whitespaces).lowercased()
        guard value.count >= Metatags.minLength else { return [] }
        return Metatags.names.filter { $0.hasPrefix(value) }.map { $0 + ":" }
    }

    @MainActor static func suggest(_ term: String, service: any MetatagSearchServing) async throws -> [TagSuggestion] {
        let (metatag, value) = split(term)
        let searchable = value.replacingOccurrences(of: "*", with: "").trimmingCharacters(in: .whitespaces).count >= Metatags.minLength
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        func named(_ name: String, complete: Bool = true) -> TagSuggestion {
            TagSuggestion(name: name, category: TagCategory.meta.rawValue, complete: complete)
        }
        func found() async throws -> [TagSuggestion] {
            // The reference's tag lookup itself refuses short and qualified terms.
            guard !value.contains(":"), value.count >= Metatags.minLength else { return [] }
            return try await service.autocomplete(value).map { TagSuggestion(name: $0.name, category: $0.category, count: $0.count) }
        }
        switch metatag {
        case nil:
            guard value.count >= Metatags.minLength else { return [] }
            let types = staticMatches("type", value).map { named($0) }
            let tags = try await found()
            return types + tags + nameMatches(value).prefix(3).map { named($0, complete: false) }
        case let metatag? where Metatags.staticValues[metatag] != nil:
            return staticMatches(metatag, value).map { named($0) }
        case let metatag? where Metatags.userNames.contains(metatag):
            guard searchable else { return [] }
            let users = try await service.users(page: 1, limit: Metatags.suggestionLimit,
                query: ["search[name_matches]": trimmed + "*", "search[order]": "post_upload_count"])
            return users.map { named("\(metatag):\($0.name)") }
        case "pool":
            guard searchable else { return [] }
            let pools = try await service.pools(page: 1, limit: Metatags.suggestionLimit,
                query: ["search[name_matches]": trimmed, "search[order]": "post_count"])
            return pools.map { named("pool:\($0.name)") }
        case let metatag? where Metatags.tagCategoryNames.contains(metatag):
            guard searchable else { return [] }
            return try await found()
        default:
            return []
        }
    }
}
