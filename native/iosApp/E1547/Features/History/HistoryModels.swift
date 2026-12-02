import Foundation
import SwiftData

@Model final class HistoryRecord {
    @Attribute(.unique) var id: UUID
    var identityID: UUID
    var visitedAt: Date
    var link: String
    var category: String
    var type: String
    var title: String?
    var subtitle: String?
    var thumbnails: [String]
    var thumbnailPostIDs: [Int64]
    init(identityID: UUID, request: HistoryRequest) {
        id = UUID(); self.identityID = identityID; visitedAt = request.visitedAt
        link = request.link; category = request.category.rawValue; type = request.type.rawValue
        title = request.title; subtitle = request.subtitle
        thumbnails = request.thumbnails; thumbnailPostIDs = request.thumbnailPostIDs
    }
}
@Model final class HistoryPreferencesRecord {
    @Attribute(.unique) var identityID: UUID
    var recording: Bool
    var trim: Bool
    init(identityID: UUID) { self.identityID = identityID; recording = true; trim = false }
}
struct HistoryPreferences: Equatable, Sendable { var recording = true; var trim = false }
struct HistoryRequest: Equatable, Sendable {
    enum Category: String, CaseIterable, Codable, Sendable { case items, searches }
    enum Kind: String, CaseIterable, Codable, Sendable { case posts, pools, topics, users, wikis }
    var visitedAt = Date.now
    let link: String
    let category: Category
    let type: Kind
    var title: String?
    var subtitle: String?
    var thumbnails: [String] = []
    var thumbnailPostIDs: [Int64] = []
    static func relativeLink(path: String, query: [String: String] = [:]) -> String {
        var url = URLComponents(); url.path = path
        if !query.isEmpty { url.queryItems = query.keys.sorted().map { URLQueryItem(name: $0, value: query[$0]) } }
        return url.string ?? path
    }
    static func thumbnailPosts(_ posts: [Post], blacklist: String) -> [Post] {
        Array(posts.filter { !$0.isDeleted && ($0.sampleURL ?? $0.previewURL) != nil && BlacklistMatcher.deniers(for: $0, rules: blacklist.components(separatedBy: .newlines)).isEmpty }.prefix(4))
    }
    func withThumbnails(_ posts: [Post], blacklist: String) -> Self {
        var result = self
        let posts = Self.thumbnailPosts(posts, blacklist: blacklist)
        result.thumbnails = posts.compactMap { ($0.sampleURL ?? $0.previewURL)?.absoluteString }
        result.thumbnailPostIDs = posts.map(\.id)
        return result
    }
}
struct HistoryItem: Identifiable, Sendable, Equatable {
    let id: UUID
    let identityID: UUID
    var request: HistoryRequest
    var hasDescription = false
    var previewLoaded = true
}
struct HistoryFilter: Equatable {
    var day: Date?
    var title = ""
    var subtitle = ""
    var link = ""
    var categories: Set<HistoryRequest.Category> = []
    var types: Set<HistoryRequest.Kind> = []
}

enum NativeSchemaV3: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(3, 0, 0) }
    static var models: [any PersistentModel.Type] { NativeSchemaV2.models + [HistoryRecord.self, HistoryPreferencesRecord.self] }
}
