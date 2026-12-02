import Foundation
import SharedAPI

struct Post: Sendable, Equatable, Identifiable, Codable {
    let id: Int64
    let previewURL: URL?
    let fileURL: URL?
    let mediaVariants: [NativeMediaVariant]
    var sampleURL: URL?
    var width = 0
    var height = 0
    var fileExtension = ""
    var fileSize: Int64 = 0
    var tags: [String: [String]] = [:]
    var uploaderID: Int64 = 0
    var uploaderName: String?
    var createdAt = ""
    var updatedAt: String?
    var score = 0
    var vote: Int?
    var isDeleted = false
    var rating = "s"
    var favoriteCount = 0
    var favorited = false
    @FavoriteStateKnowledge var favoriteStateKnown = true
    var commentCount = 0
    var description = ""
    var sources: [String] = []
    var poolIDs: [Int64] = []
    var parentID: Int64?
    var children: [Int64] = []
    var hasChildren = false
    var deletionReason: String?
}


/// The reduced post e621 returns from similarity endpoints: flat tags, no
/// media variants or relations.
struct PostSummary: Sendable, Equatable, Identifiable {
    let id: Int64
    let previewURL: URL?
    let sampleURL: URL?
    let fileURL: URL?
    let width: Int
    let height: Int
    let fileExtension: String
    let fileSize: Int64
    let tags: [String]
    let rating: String
    let uploaderID: Int64
    let uploaderName: String?
    let createdAt: String
    let score: Int
    let favoriteCount: Int
    let favorited: Bool
    let commentCount: Int
    let isDeleted: Bool
    let poolIDs: [Int64]

    /// The blacklist and tiles read posts; flat tags sit under one unnamed category.
    var post: Post {
        Post(id: id, previewURL: previewURL, fileURL: fileURL, mediaVariants: [], sampleURL: sampleURL,
             width: width, height: height, fileExtension: fileExtension, fileSize: fileSize, tags: ["": tags],
             uploaderID: uploaderID, uploaderName: uploaderName, createdAt: createdAt, score: score,
             isDeleted: isDeleted, rating: rating, favoriteCount: favoriteCount, favorited: favorited,
             commentCount: commentCount, poolIDs: poolIDs)
    }
}

/// Synthetic posts and older native notification snapshots predate the wire
/// marker. Keep that constructor/decoding compatibility; fresh server copies
/// always supply the decoder's explicit knowledge bit.
@propertyWrapper struct FavoriteStateKnowledge: Sendable, Equatable, Codable {
    var wrappedValue: Bool
    init(wrappedValue: Bool) { self.wrappedValue = wrappedValue }
    init(from decoder: any Decoder) throws { wrappedValue = try decoder.singleValueContainer().decode(Bool.self) }
    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer(); try container.encode(wrappedValue)
    }
}
extension KeyedDecodingContainer {
    func decode(_ type: FavoriteStateKnowledge.Type, forKey key: Key) throws -> FavoriteStateKnowledge {
        try decodeIfPresent(type, forKey: key) ?? FavoriteStateKnowledge(wrappedValue: true)
    }
}


struct NativeMediaVariant: Sendable, Equatable, Codable {
    let url: URL?
    let container: String?
    let codec: String?
    let width: Int?
    let height: Int?
    let fps: Double?
    let role: String
}

enum NativeAPIError: Error, Sendable, Equatable {
    case http(status: Int)
    case transport
    case invalidPayload
    case closed
    case authentication
    case challenge
    case rateLimited
    case validation
    case storage
}

/// Only this main-actor boundary owns the Kotlin client. Callbacks immediately copy
/// DTOs into Sendable Swift values before resuming another actor.
@MainActor
final class NativeAPI: PostServing, PostWriting {
    let postMutations = PostMutationStore()
    let community = CommunityChanges()
    var postState: PostMutationStore? { postMutations }
    private var operations: [UUID: @Sendable () -> Void] = [:]
    private var username: String?
    private let client: ApiClient
    private var requests: [UUID: PendingRequest<Post>] = [:]
    private var accountRequests: [UUID: PendingRequest<AccountProfile>] = [:]
    private var statusRequests: [UUID: PendingRequest<Int>] = [:]
    private var pageRequests: [UUID: PendingRequest<PostPage>] = [:]
    private var tagRequests: [UUID: PendingRequest<[PostTag]>] = [:]
    private var isClosed = false

    init(baseURL: String, userAgent: String = "e1547-native/0.1 (P0 contract probe)") {
        client = ApiClient(baseUrl: baseURL, userAgent: userAgent)
    }

    init(identity: Identity, secrets: IdentitySecrets, userAgent: String = AccountSession.userAgent) {
        username = identity.username
        let host = URL(string: identity.host)?.host ?? ""
        client = ApiClient(config: ApiSessionConfig(baseUrl: identity.host, userAgent: userAgent,
            username: identity.username, apiKey: secrets.apiKey, cookie: secrets.cookieHeader(host: host), headers: secrets.headers))
    }

    func account(username: String) async throws -> AccountProfile {
        guard !isClosed else { throw NativeAPIError.closed }
        try Task.checkCancellation()
        let token = UUID(), pending = PendingRequest<AccountProfile>()
        accountRequests[token] = pending
        defer { accountRequests[token] = nil }
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard pending.install(continuation) else { return }
                pending.install(client.fetchAccount(username: username) { @Sendable response in
                    if let error = response.error { pending.finish(.failure(Self.copyFailure(error))); return }
                    guard let account = response.account else { pending.finish(.failure(NativeAPIError.invalidPayload)); return }
                    pending.finish(.success(AccountProfile(id: account.id, name: account.name,
                        avatarID: account.avatarId?.int64Value, hasCroppedAvatar: account.hasCroppedAvatar,
                        blacklist: account.blacklistedTags, pageSize: account.perPage?.intValue,
                        level: account.level?.intValue, levelName: account.levelString)))
                })
            }
        } onCancel: { pending.cancel() }
        try Task.checkCancellation()
        guard !isClosed else { throw CancellationError() }
        return result
    }

    func status() async throws -> Int {
        guard !isClosed else { throw NativeAPIError.closed }
        try Task.checkCancellation()
        let token = UUID(), pending = PendingRequest<Int>()
        statusRequests[token] = pending
        defer { statusRequests[token] = nil }
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard pending.install(continuation) else { return }
                pending.install(client.checkStatus { @Sendable response in
                    if let error = response.error { pending.finish(.failure(Self.copyFailure(error))); return }
                    guard let status = response.statusCode else { pending.finish(.failure(NativeAPIError.invalidPayload)); return }
                    pending.finish(.success(status.intValue))
                })
            }
        } onCancel: { pending.cancel() }
        try Task.checkCancellation()
        guard !isClosed else { throw CancellationError() }
        return result
    }

    nonisolated private static func copyFailure(_ failure: ApiFailure) -> Error {
        switch failure.kind {
        case .cancelled: return CancellationError()
        case .invalidResponse: return NativeAPIError.invalidPayload
        case .closed: return NativeAPIError.closed
        case .authentication: return NativeAPIError.authentication
        case .challenge: return NativeAPIError.challenge
        case .rateLimited: return NativeAPIError.rateLimited
        case .validation: return NativeAPIError.validation
        default:
            if let status = failure.statusCode { return NativeAPIError.http(status: status.intValue) }
            return NativeAPIError.transport
        }
    }

    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
        guard !isClosed else { throw NativeAPIError.closed }
        let expression = SearchExpression(raw: query["tags"] ?? "")
        if let username, expression.value(for: "fav") == username,
           expression.tokens.count == 1 || (expression.tokens.count == 2 && expression.value(for: "order") == "fav") {
            var query = query; query["tags"] = nil
            return try await favorites(page: page, limit: limit, query: query)
        }
        guard let pageValue = Int32(exactly: page), let limitValue = Int32(exactly: limit) else { throw NativeAPIError.validation }
        try Task.checkCancellation()
        let observedRevision = postMutations.revision
        let token = UUID(), pending = PendingRequest<PostPage>()
        pageRequests[token] = pending
        defer { pageRequests[token] = nil }
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard pending.install(continuation) else { return }
                pending.install(client.fetchPosts(page: pageValue, limit: limitValue, query: query) { @Sendable response in
                    if let failure = response.error { pending.finish(.failure(Self.copyFailure(failure))); return }
                    pending.finish(.success(PostPage(posts: response.posts.map(Self.copyPost), page: Int(response.page), rawCount: Int(response.rawCount))))
                })
            }
        } onCancel: { pending.cancel() }
        try Task.checkCancellation()
        guard !isClosed else { throw CancellationError() }
        postMutations.ingest(result.posts, observedRevision: observedRevision)
        return result
    }

    func autocomplete(_ search: String) async throws -> [PostTag] {
        guard !isClosed else { throw NativeAPIError.closed }
        try Task.checkCancellation()
        let token = UUID(), pending = PendingRequest<[PostTag]>()
        tagRequests[token] = pending
        defer { tagRequests[token] = nil }
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard pending.install(continuation) else { return }
                pending.install(client.autocompleteTags(search: search) { @Sendable response in
                    if let failure = response.error { pending.finish(.failure(Self.copyFailure(failure))); return }
                    pending.finish(.success(response.tags.map { PostTag(id: $0.id, name: $0.name, count: Int($0.count), category: Int($0.category)) }))
                })
            }
        } onCancel: { pending.cancel() }
        try Task.checkCancellation()
        guard !isClosed else { throw CancellationError() }
        return result
    }

    func post(id: Int64) async throws -> Post {
        let observedRevision = postMutations.revision
        guard !isClosed else { throw NativeAPIError.closed }
        try Task.checkCancellation()
        let token = UUID()
        let pending = PendingRequest<Post>()
        requests[token] = pending
        defer { requests[token] = nil }
        let value = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard pending.install(continuation) else { return }
                // A K/N completion is not actor-annotated. @Sendable prevents the
                // closure from inheriting MainActor and trapping on a Darwin worker.
                let call = client.fetchPost(id: id) { @Sendable response in
                    pending.finish(Self.copy(response))
                }
                pending.install(call)
            }
        } onCancel: {
            pending.cancel()
        }
        try Task.checkCancellation()
        guard !isClosed else { throw CancellationError() }
        postMutations.ingest([value], observedRevision: observedRevision)
        return value
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        postMutations.close()
        for cancel in operations.values { cancel() }
        operations.removeAll()
        // Closing Kotlin intentionally suppresses callbacks; settle Swift waiters first.
        for request in requests.values { request.cancel() }
        requests.removeAll()
        for request in accountRequests.values { request.cancel() }
        for request in statusRequests.values { request.cancel() }
        accountRequests.removeAll(); statusRequests.removeAll()
        for request in pageRequests.values { request.cancel() }
        for request in tagRequests.values { request.cancel() }
        pageRequests.removeAll(); tagRequests.removeAll()
        client.close()
    }

    nonisolated private static func copy(_ response: PostResponse) -> Result<Post, Error> {
        if let failure = response.error { return .failure(copyFailure(failure)) }
        guard let post = response.post else { return .failure(NativeAPIError.invalidPayload) }
        return .success(copyPost(post))
    }

    /// Only remote HTTP(S) URLs may cross the wire boundary. Explicit bundled
    /// probes still construct their own local-file values without this decoder.
    nonisolated static func remoteURL(_ value: String?) -> URL? {
        guard let value, let components = URLComponents(string: value),
              ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
              let host = components.host, !host.isEmpty, components.user == nil, components.password == nil else { return nil }
        return components.url
    }

    nonisolated private static func copyPost(_ post: ApiPost) -> Post {
        let variants = post.mediaVariants.map { item in
            NativeMediaVariant(url: remoteURL(item.url), container: item.container, codec: item.codec,
                width: item.width?.intValue, height: item.height?.intValue,
                fps: item.fps?.doubleValue, role: item.role)
        }
        return Post(id: post.id, previewURL: remoteURL(post.previewUrl),
            fileURL: remoteURL(post.fileUrl), mediaVariants: variants,
            sampleURL: remoteURL(post.sampleUrl), width: Int(post.width), height: Int(post.height),
            fileExtension: post.fileExtension, fileSize: post.fileSize, tags: post.tags,
            uploaderID: post.uploaderId, uploaderName: post.uploaderName, createdAt: post.createdAt,
            updatedAt: post.updatedAt, score: Int(post.score), vote: post.vote?.intValue,
            isDeleted: post.deleted, rating: post.rating, favoriteCount: Int(post.favoriteCount), favorited: post.favorited, favoriteStateKnown: post.favoriteStateKnown,
            commentCount: Int(post.commentCount), description: post.description_, sources: post.sources,
            poolIDs: post.poolIds.map(\.int64Value), parentID: post.parentId?.int64Value,
            children: post.children.map(\.int64Value), hasChildren: post.hasChildren, deletionReason: post.deletionReason)
    }
}

extension NativeAPI {
    private func perform<Value: Sendable>(_ start: (@escaping @Sendable (Result<Value, Error>) -> Void) -> ApiCall) async throws -> Value {
        guard !isClosed else { throw NativeAPIError.closed }
        try Task.checkCancellation()
        let token = UUID(), pending = PendingRequest<Value>()
        operations[token] = { pending.cancel() }
        defer { operations[token] = nil }
        let value = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard pending.install(continuation) else { return }
                pending.install(start { @Sendable result in pending.finish(result) })
            }
        } onCancel: { pending.cancel() }
        try Task.checkCancellation()
        guard !isClosed else { throw CancellationError() }
        return value
    }
    private func write(_ start: (@escaping @Sendable (StatusResponse) -> Void) -> ApiCall) async throws {
        let _: Int = try await perform { finish in
            start { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                guard let status = response.statusCode else { finish(.failure(NativeAPIError.invalidPayload)); return }
                finish(.success(status.intValue))
            }
        }
    }
    func setFavorite(id: Int64, favorite: Bool) async throws {
        try await write { finish in
            favorite ? client.addFavorite(postId: id, completion: finish) : client.removeFavorite(postId: id, completion: finish)
        }
    }
    func vote(id: Int64, score: Int, noUnvote: Bool) async throws {
        guard [-1, 1].contains(score) else { throw NativeAPIError.validation }
        try await write { client.votePost(postId: id, score: Int32(score), noUnvote: noUnvote, completion: $0) }
    }
    func edit(id: Int64, fields: [PostEditField]) async throws {
        guard !fields.isEmpty else { return }
        let values = fields.map { ApiFormField(name: $0.name, value: $0.value) }
        try await write { client.editPost(postId: id, fields: values, completion: $0) }
    }
    func favorites(page: Int, limit: Int, query: [String: String] = [:]) async throws -> PostPage {
        guard let page = Int32(exactly: page), let limit = Int32(exactly: limit) else { throw NativeAPIError.validation }
        let observedRevision = postMutations.revision
        var query = query; query["tags"] = nil
        let result: PostPage = try await perform { finish in
            client.fetchFavorites(page: page, limit: limit, query: query) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                finish(.success(PostPage(posts: response.posts.map(Self.copyPost), page: Int(response.page), rawCount: Int(response.rawCount))))
            }
        }
        postMutations.ingest(result.posts, observedRevision: observedRevision)
        return result
    }
    func pool(id: Int64) async throws -> NativePool {
        try await perform { finish in
            client.fetchPool(id: id) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                guard let pool = response.pool else { finish(.failure(NativeAPIError.invalidPayload)); return }
                finish(.success(Self.copyPool(pool)))
            }
        }
    }
    func pools(page: Int, limit: Int, query: [String: String]) async throws -> [NativePool] {
        guard let page = Int32(exactly: page), let limit = Int32(exactly: limit) else { throw NativeAPIError.validation }
        return try await perform { finish in
            client.fetchPools(page: page, limit: limit, query: query) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                finish(.success(response.pools.map(Self.copyPool)))
            }
        }
    }
    func previewTags(_ tags: String) async throws -> [NativeTagPreview] {
        try await perform { finish in
            client.previewTags(tags: tags) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                finish(.success(response.tags.map {
                    NativeTagPreview(tagID: $0.id?.int64Value, name: $0.name, category: $0.category?.intValue,
                                     count: $0.postCount?.intValue, implies: $0.implies, alias: $0.alias, resolved: $0.resolved)
                }))
            }
        }
    }
    func artistRecommendations(postID: Int64, limit: Int? = nil) async throws -> [PostSummary] {
        let limitValue = try limit.map { value -> KotlinInt in
            guard let value = Int32(exactly: value) else { throw NativeAPIError.validation }
            return KotlinInt(int: value)
        }
        return try await perform { finish in
            client.fetchArtistRecommendations(postId: postID, limit: limitValue) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                finish(.success(response.posts.map(Self.copySummary)))
            }
        }
    }
    nonisolated private static func copySummary(_ value: ApiPostSummary) -> PostSummary {
        PostSummary(id: value.id, previewURL: remoteURL(value.previewUrl), sampleURL: remoteURL(value.sampleUrl),
                    fileURL: remoteURL(value.fileUrl), width: Int(value.width), height: Int(value.height),
                    fileExtension: value.fileExtension, fileSize: value.fileSize, tags: value.tags, rating: value.rating,
                    uploaderID: value.uploaderId, uploaderName: value.uploaderName, createdAt: value.createdAt,
                    score: Int(value.score), favoriteCount: Int(value.favoriteCount), favorited: value.favorited,
                    commentCount: Int(value.commentCount), isDeleted: value.deleted, poolIDs: value.poolIds.map(\.int64Value))
    }
    nonisolated private static func copyPool(_ value: ApiPool) -> NativePool {
        NativePool(id: value.id, name: value.name, description: value.description_, postIDs: value.postIds.map(\.int64Value),
                   postCount: Int(value.postCount), active: value.active, createdAt: value.createdAt, updatedAt: value.updatedAt)
    }
}

extension NativeAPI {
    func user(lookup: String) async throws -> NativeUser {
        try await perform { finish in
            client.fetchUser(lookup: lookup) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                guard let value = response.user else { finish(.failure(NativeAPIError.invalidPayload)); return }
                finish(.success(Self.copyUser(value)))
            }
        }
    }
    func users(page: Int, limit: Int, query: [String: String]) async throws -> [NativeUser] {
        guard let page = Int32(exactly: page), let limit = Int32(exactly: limit) else { throw NativeAPIError.validation }
        return try await perform { finish in
            client.fetchUsers(page: page, limit: limit, query: query) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                finish(.success(response.users.map(Self.copyUser)))
            }
        }
    }
    nonisolated private static func copyUser(_ v: ApiUser) -> NativeUser {
        NativeUser(id: v.id, name: v.name, avatarID: v.avatarId?.int64Value, hasCroppedAvatar: v.hasCroppedAvatar, about: v.about, artInfo: v.artInfo, createdAt: v.createdAt, level: v.levelString, favoriteCount: Int(v.favoriteCount), editCount: Int(v.postUpdateCount), uploadCount: Int(v.postUploadCount), forumCount: Int(v.forumPostCount), commentCount: Int(v.commentCount),
                   poolEditCount: v.poolUpdateCount?.intValue, artistEditCount: v.artistUpdateCount?.intValue, wikiEditCount: v.wikiUpdateCount?.intValue,
                   noteEditCount: v.noteUpdateCount?.intValue, uploadKarma: v.uploadKarma?.intValue, uploadSlots: v.uploadSlots?.intValue,
                   positiveFeedback: v.positiveFeedbackCount?.intValue, neutralFeedback: v.neutralFeedbackCount?.intValue,
                   negativeFeedback: v.negativeFeedbackCount?.intValue, canApprovePosts: v.canApprovePosts, canUploadFree: v.canUploadFree,
                   banned: v.banned, verified: v.verified)
    }
    func wiki(lookup: String) async throws -> NativeWiki {
        try await perform { finish in
            client.fetchWiki(lookup: lookup) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                guard let value = response.wiki else { finish(.failure(NativeAPIError.invalidPayload)); return }
                finish(.success(Self.copyWiki(value)))
            }
        }
    }
    nonisolated private static func copyWiki(_ v: ApiWiki) -> NativeWiki { NativeWiki(id: v.id, title: v.title, body: v.body, createdAt: v.createdAt, updatedAt: v.updatedAt, otherNames: v.otherNames, locked: v.locked) }
    func comment(id: Int64) async throws -> NativeComment {
        try await perform { finish in
            client.fetchComment(id: id) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                guard let value = response.comment else { finish(.failure(NativeAPIError.invalidPayload)); return }
                finish(.success(Self.copyComment(value)))
            }
        }
    }
    nonisolated private static func copyComment(_ v: ApiComment) -> NativeComment { NativeComment(id: v.id, postID: v.postId, body: v.body, creatorID: v.creatorId, creatorName: v.creatorName, createdAt: v.createdAt, updatedAt: v.updatedAt, score: Int(v.score), vote: v.vote?.intValue, warning: v.warning, hidden: v.hidden) }
    func topic(id: Int64) async throws -> NativeTopic {
        try await perform { finish in
            client.fetchTopic(id: id) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                guard let value = response.topic else { finish(.failure(NativeAPIError.invalidPayload)); return }
                finish(.success(Self.copyTopic(value)))
            }
        }
    }
    nonisolated private static func copyTopic(_ v: ApiTopic) -> NativeTopic { NativeTopic(id: v.id, title: v.title, creatorID: v.creatorId, creatorName: v.creatorName, createdAt: v.createdAt, updatedAt: v.updatedAt, updaterID: v.updaterId?.int64Value, updaterName: v.updaterName, responseCount: Int(v.responseCount), sticky: v.sticky, locked: v.locked, hidden: v.hidden, categoryID: Int(v.categoryId)) }
    func reply(id: Int64) async throws -> NativeReply {
        try await perform { finish in
            client.fetchReply(id: id) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                guard let value = response.reply else { finish(.failure(NativeAPIError.invalidPayload)); return }
                finish(.success(Self.copyReply(value)))
            }
        }
    }
    nonisolated private static func copyReply(_ v: ApiReply) -> NativeReply { NativeReply(id: v.id, topicID: v.topicId, body: v.body, creatorID: v.creatorId, creatorName: v.creatorName, createdAt: v.createdAt, updatedAt: v.updatedAt, updaterID: v.updaterId?.int64Value, updaterName: v.updaterName, warning: v.warning, hidden: v.hidden) }
    nonisolated private static func copyFlag(_ v: ApiFlag) -> NativeFlag { NativeFlag(id: v.id, postID: v.postId, createdAt: v.createdAt, updatedAt: v.updatedAt, reason: v.reason, creatorID: v.creatorId, resolved: v.resolved, deletion: v.deletion, type: v.type) }
    func comments(page: Int, limit: Int, query: [String: String]) async throws -> [NativeComment] {
        guard let page = Int32(exactly: page), let limit = Int32(exactly: limit) else { throw NativeAPIError.validation }
        return try await perform { finish in
            client.fetchComments(page: page, limit: limit, query: query) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                finish(.success(response.comments.map(Self.copyComment)))
            }
        }
    }
    func topics(page: Int, limit: Int, query: [String: String]) async throws -> [NativeTopic] {
        guard let page = Int32(exactly: page), let limit = Int32(exactly: limit) else { throw NativeAPIError.validation }
        return try await perform { finish in
            client.fetchTopics(page: page, limit: limit, query: query) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                finish(.success(response.topics.map(Self.copyTopic)))
            }
        }
    }
    func replies(page: Int, limit: Int, query: [String: String]) async throws -> [NativeReply] {
        guard let page = Int32(exactly: page), let limit = Int32(exactly: limit) else { throw NativeAPIError.validation }
        return try await perform { finish in
            client.fetchReplies(page: page, limit: limit, query: query) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                finish(.success(response.replies.map(Self.copyReply)))
            }
        }
    }
    func wikis(page: Int, limit: Int, query: [String: String]) async throws -> [NativeWiki] {
        guard let page = Int32(exactly: page), let limit = Int32(exactly: limit) else { throw NativeAPIError.validation }
        return try await perform { finish in
            client.fetchWikis(page: page, limit: limit, query: query) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                finish(.success(response.pages.map(Self.copyWiki)))
            }
        }
    }
    func flags(page: Int, limit: Int, query: [String: String]) async throws -> [NativeFlag] {
        guard let page = Int32(exactly: page), let limit = Int32(exactly: limit) else { throw NativeAPIError.validation }
        return try await perform { finish in
            client.fetchFlags(page: page, limit: limit, query: query) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                finish(.success(response.flags.map(Self.copyFlag)))
            }
        }
    }
    func createComment(postID: Int64, body: String) async throws {
        try await write { client.createComment(postId: postID, body: body, completion: $0) }
        postMutations.incrementCommentCount(id: postID); community.changed()
    }
    func updateComment(id: Int64, body: String) async throws {
        try await write { client.updateComment(id: id, body: body, completion: $0) }; community.changed()
    }
    func voteComment(id: Int64, score: Int, noUnvote: Bool) async throws -> NativeVote {
        guard [-1, 1].contains(score) else { throw NativeAPIError.validation }
        return try await perform { finish in
            client.voteComment(id: id, score: Int32(score), noUnvote: noUnvote) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                guard let value = response.vote else { finish(.failure(NativeAPIError.invalidPayload)); return }
                finish(.success(NativeVote(score: Int(value.score), ours: Int(value.ourScore))))
            }
        }
    }
    func createReply(topicID: Int64, body: String) async throws {
        try await write { client.createReply(topicId: topicID, body: body, completion: $0) }; community.changed()
    }
    func updateReply(id: Int64, body: String) async throws {
        try await write { client.updateReply(id: id, body: body, completion: $0) }; community.changed()
    }
    func createFlag(postID: Int64, reason: String, parentID: Int64?) async throws {
        try await write { client.createFlag(postId: postID, reasonName: reason, parentId: parentID.map { KotlinLong(longLong: $0) }, completion: $0) }
    }
    func createTicket(type: String, id: Int64, reason: String, category: Int?) async throws {
        let categoryValue: KotlinInt?
        if let category {
            guard let value = Int32(exactly: category) else { throw NativeAPIError.validation }
            categoryValue = KotlinInt(int: value)
        } else { categoryValue = nil }
        try await write { client.createTicket(type: type, itemId: id, reason: reason, reportReason: categoryValue, completion: $0) }
    }
    func aliases(tag: String) async throws -> [NativeTagAlias] {
        try await perform { finish in
            client.fetchTagAliases(page: 1, limit: 75, query: ["search[antecedent_name]": tag]) { @Sendable response in
                if let error = response.error { finish(.failure(Self.copyFailure(error))); return }
                finish(.success(response.aliases.map { NativeTagAlias(antecedent: $0.antecedentName, consequent: $0.consequentName, status: $0.status) }))
            }
        }
    }
    func updateBlacklist(username: String, value: String) async throws {
        try await write { client.updateBlacklist(username: username, blacklistedTags: value, completion: $0) }
    }
}

/// The lock covers all mutable state and the Kotlin cancellation handle. Resuming
/// outside the lock permits synchronous callbacks and cancellation in any order.
final class PendingRequest<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    private var handle: ApiCall?
    private var result: Result<Value, Error>?

    func install(_ continuation: CheckedContinuation<Value, Error>) -> Bool {
        let completed = lock.withLock { () -> Result<Value, Error>? in
            if let result { return result }
            self.continuation = continuation
            return nil
        }
        if let completed { continuation.resume(with: completed); return false }
        return true
    }

    func install(_ handle: ApiCall) {
        let completed = lock.withLock {
            guard result == nil else { return true }
            self.handle = handle
            return false
        }
        if completed { handle.cancel() }
    }

    func finish(_ value: Result<Value, Error>) {
        let waiter = lock.withLock {
            guard result == nil else { return nil as CheckedContinuation<Value, Error>? }
            result = value
            handle = nil
            defer { continuation = nil }
            return continuation
        }
        waiter?.resume(with: value)
    }

    func cancel() {
        let state = lock.withLock { () -> (CheckedContinuation<Value, Error>?, ApiCall?) in
            guard result == nil else { return (nil, nil) }
            result = .failure(CancellationError())
            defer { continuation = nil; handle = nil }
            return (continuation, handle)
        }
        state.1?.cancel()
        state.0?.resume(throwing: CancellationError())
    }
}

struct AccountProfile: Sendable, Equatable {
    let id: Int64
    let name: String
    let avatarID: Int64?
    let hasCroppedAvatar: Bool
    let blacklist: String?
    let pageSize: Int?
    let level: Int?
    let levelName: String?
}
