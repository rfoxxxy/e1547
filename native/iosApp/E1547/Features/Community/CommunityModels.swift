import Foundation
import Observation

struct NativeUser: Identifiable, Sendable, Equatable {
    let id: Int64
    let name: String
    let avatarID: Int64?
    let hasCroppedAvatar: Bool
    let about: String?
    let artInfo: String?
    let createdAt: String
    let level: String
    let favoriteCount: Int
    let editCount: Int
    let uploadCount: Int
    let forumCount: Int
    let commentCount: Int
    var poolEditCount: Int?
    var artistEditCount: Int?
    var wikiEditCount: Int?
    var noteEditCount: Int?
    var uploadKarma: Int?
    var uploadSlots: Int?
    var positiveFeedback: Int?
    var neutralFeedback: Int?
    var negativeFeedback: Int?
    var canApprovePosts = false
    var canUploadFree = false
    var banned = false
    /// The server omits the flag for activated accounts.
    var verified = true
}
struct NativeWiki: Identifiable, Sendable, Equatable {
    let id: Int64
    let title: String
    let body: String
    let createdAt: String
    let updatedAt: String?
    let otherNames: [String]
    let locked: Bool
}
struct NativeComment: Identifiable, Sendable, Equatable {
    let id: Int64
    let postID: Int64
    var body: String
    let creatorID: Int64
    let creatorName: String
    let createdAt: String
    var updatedAt: String?
    var score: Int
    var vote: Int?
    let warning: String?
    let hidden: Bool
}
struct NativeTopic: Identifiable, Sendable, Equatable {
    let id: Int64
    let title: String
    let creatorID: Int64
    let creatorName: String
    let createdAt: String
    let updatedAt: String?
    let updaterID: Int64?
    let updaterName: String?
    var responseCount: Int
    let sticky: Bool
    let locked: Bool
    let hidden: Bool
    let categoryID: Int
}
struct NativeReply: Identifiable, Sendable, Equatable {
    let id: Int64
    let topicID: Int64
    var body: String
    let creatorID: Int64
    let creatorName: String
    let createdAt: String
    var updatedAt: String?
    let updaterID: Int64?
    let updaterName: String?
    let warning: String?
    let hidden: Bool
}
struct NativeVote: Sendable { let score: Int; let ours: Int }
struct NativeFlag: Identifiable, Sendable, Equatable {
    let id: Int64
    let postID: Int64
    let createdAt: String
    let updatedAt: String?
    let reason: String
    let creatorID: Int64
    let resolved: Bool
    let deletion: Bool
    let type: String
}

@MainActor @Observable final class CommunityChanges {
    private(set) var revision = UUID()
    func changed() { revision = UUID() }
}

/// Pagination terminates on raw empty pages, including when every fetched row
/// is filtered by an author block or the forum category preference.
@MainActor @Observable final class CommunityListModel<Item: Identifiable & Sendable> where Item.ID == Int64 {
    private(set) var items: [Item] = []
    private(set) var loading = false
    private(set) var hasMore = true
    private(set) var error: NativeAPIError?
    private(set) var busy: Set<Int64> = []
    private(set) var operationError: NativeAPIError?
    private(set) var revision = UUID()
    private var page = 1
    private var task: Task<Void, Never>?
    private let fetch: (Int) async throws -> [Item]
    var permits: (Item) -> Bool
    /// Each fetched page, as the server returned it, for per-page side loads such as author avatars.
    @ObservationIgnored var pageLoaded: (([Item]) -> Void)?
    var visible: [Item] { items.filter(permits) }
    init(fetch: @escaping (Int) async throws -> [Item], permits: @escaping (Item) -> Bool = { _ in true }) {
        self.fetch = fetch; self.permits = permits
    }
    func loadMore() {
        guard !loading, hasMore else { return }
        loading = true
        let revision = revision
        task = Task {
            defer { if self.revision == revision { self.loading = false } }
            do {
                repeat {
                    let values = try await fetch(page)
                    try Task.checkCancellation()
                    guard self.revision == revision else { return }
                    var ids = Set(items.map(\.id))
                    items += values.filter { ids.insert($0.id).inserted }
                    page += 1; hasMore = !values.isEmpty; error = nil
                    if !values.isEmpty { pageLoaded?(values) }
                } while hasMore && visible.isEmpty
            } catch is CancellationError { }
            catch { if self.revision == revision { self.error = error as? NativeAPIError ?? .transport } }
        }
    }
    func refresh() async {
        cancel(); items = []; page = 1; hasMore = true; error = nil
        loadMore(); await task?.value
    }
    func pauseLoading() { task?.cancel(); task = nil; loading = false }
    func cancel() { revision = UUID(); task?.cancel(); task = nil; loading = false; busy = [] }
    func clearOperationError() { operationError = nil }
    func update(_ item: Item) { if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item } }
    func mutate(id: Int64, optimistic: Item, write: () async throws -> Item?) async throws {
        guard let before = items.first(where: { $0.id == id }), !busy.contains(id) else { throw NativeAPIError.validation }
        let revision = revision
        busy.insert(id); operationError = nil; update(optimistic)
        defer { if self.revision == revision { busy.remove(id) } }
        do {
            let accepted = try await write()
            try Task.checkCancellation()
            guard self.revision == revision else { throw CancellationError() }
            if let accepted { update(accepted) }
        } catch {
            if self.revision == revision {
                update(before)
                if !(error is CancellationError) { self.operationError = error as? NativeAPIError ?? .transport }
            }
            throw error
        }
    }
}

struct CommunityQuote {
    static func make(body: String, author: String, authorID: Int64) -> String {
        let pattern = #"\[quote\]"[\S\s]*?":/user(s|/show)/\d* said:[\S\s]*?\[/quote\]"#
        var content = body
        if let match = content.range(of: pattern, options: .regularExpression) { content.removeSubrange(match) }
        content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return "[quote]\"\(author)\":/users/\(authorID) said:\n\(content)[/quote]\n"
    }
}
