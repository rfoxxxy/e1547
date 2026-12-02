import Foundation

/// Logical pages interleave balanced tag groups. Empty groups are remembered
/// independently, so one exhausted group cannot truncate the remaining tags.
@MainActor final class TimelinePosts: PostServing {
    private let service: any PostServing
    let groups: [[String]]
    private var exhausted: Set<Int> = []
    var postState: PostMutationStore? { service.postState }
    init(records: [SavedExpression], service: any PostServing) {
        groups = FollowLogic.timelineGroups(records); self.service = service
    }
    private init(groups: [[String]], service: any PostServing, exhausted: Set<Int>) {
        self.groups = groups; self.service = service; self.exhausted = exhausted
    }
    func reconnecting(to service: any PostServing) -> any PostServing { TimelinePosts(groups: groups, service: service, exhausted: exhausted) }
    func post(id: Int64) async throws -> Post { try await service.post(id: id) }
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
        guard !groups.isEmpty else { return PostPage(posts: [], page: page, rawCount: 0) }
        guard page > 0 else { throw NativeAPIError.validation }
        if page == 1 { exhausted = [] }
        var logical = page
        while exhausted.count < groups.count {
            let group = (logical - 1) % groups.count
            let sitePage = (logical - 1) / groups.count + 1
            if exhausted.contains(group) { logical += 1; continue }
            let followed = groups[group].map { "~" + $0 }.joined(separator: " ")
            let filters = (query["tags"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var scopedQuery = query
            // e621's TagQuery treats an unprefixed whitespace-delimited group
            // as mandatory. User ~terms must not join the follow alternatives.
            scopedQuery["tags"] = filters.isEmpty ? followed : "( \(followed) ) \(filters)"
            let result = try await service.posts(page: sitePage, limit: limit, query: scopedQuery)
            try Task.checkCancellation()
            if result.rawCount == 0 { exhausted.insert(group); logical += 1; continue }
            return PostPage(posts: result.posts, page: logical, rawCount: result.rawCount)
        }
        return PostPage(posts: [], page: logical, rawCount: 0)
    }
}
