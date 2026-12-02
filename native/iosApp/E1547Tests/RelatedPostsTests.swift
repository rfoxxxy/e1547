import XCTest
import Network
@testable import E1547

@MainActor final class RelatedPostsTests: XCTestCase {
    func testArtistFilterDropsWarningPseudoArtistsForRecommendationsAndDownloads() {
        let tags = ["epilepsy_warning", "alpha", "conditional_dnp", "sound_warning", "avoid_posting", "beta"]
        XCTAssertEqual(ArtistTags.filter(tags), ["alpha", "beta"])
        var post = post(7); post.fileExtension = "png"
        post.tags = ["artist": ["conditional_dnp", "sound_warning"]]
        XCTAssertEqual(PostDownloadName.filename(for: post), "7.png")
        post.tags = ["artist": ["avoid_posting", "alpha"]]
        XCTAssertEqual(PostDownloadName.filename(for: post), "alpha - 7.png")
    }

    func testSeeAllSearchesTheArtistOrAnyOfSeveral() {
        XCTAssertEqual(ArtistTags.search(["alpha"]), "alpha")
        XCTAssertEqual(ArtistTags.search(["alpha", "beta"]), "~alpha ~beta")
    }

    func testRecommendationsUseThePageBlacklistOnFlatTags() {
        let model = PostsModel(service: GalleryFixture(), sessionID: UUID(), query: "", blacklist: "cat\ntagcount:3", limit: 75)
        let shown = summary(1, tags: ["dog"])
        let blocked = summary(2, tags: ["cat", "dog"])
        let counted = summary(3, tags: ["a", "b", "c"])
        XCTAssertEqual(ArtistRecommendations.visible([shown, blocked, counted], model: model).map(\.id), [1])
        model.allowedPosts.insert(2)
        model.allowedRules.insert("tagcount:3")
        XCTAssertEqual(ArtistRecommendations.visible([shown, blocked, counted], model: model).map(\.id), [1, 2, 3])
        model.blacklistEnabled = false
        model.allowedPosts = []; model.allowedRules = []
        XCTAssertEqual(ArtistRecommendations.visible([shown, blocked, counted], model: model).map(\.id), [1, 2, 3])
    }

    func testGalleryQueriesMatchTheReference() {
        XCTAssertEqual(RelatedGallery.children(of: 5), "parent:5 order:id")
        XCTAssertEqual(RelatedGallery.ids([3, 1, 2]), "id:3,1,2")
        XCTAssertEqual(RelatedGallery.orderedIDs("id:3,1,2"), [3, 1, 2])
        XCTAssertNil(RelatedGallery.orderedIDs("id:3"), "A single id is an ordinary search")
        XCTAssertNil(RelatedGallery.orderedIDs("id:3,x"))
        XCTAssertNil(RelatedGallery.orderedIDs("id:3,1 cat"))
        XCTAssertTrue(RelatedGallery.isSinglePage("parent:5 order:id", knownChildren: 320))
        XCTAssertFalse(RelatedGallery.isSinglePage("parent:5 order:id", knownChildren: 321))
        XCTAssertFalse(RelatedGallery.isSinglePage("parent:5 order:id", knownChildren: 0))
        XCTAssertTrue(RelatedGallery.isSinglePage("id:3,1", knownChildren: 0))
    }

    func testIDListSearchKeepsListOrderInOneRequest() async {
        let service = GalleryFixture()
        service.results = ["id:3,1,2": [post(1), post(2), post(3)]]
        let model = PostsModel(service: service, sessionID: UUID(), query: "id:3,1,2", blacklist: "", limit: 75)
        model.orderedIDList = true
        model.loadMore(); await model.waitForLoading()
        XCTAssertEqual(model.visiblePosts.map(\.id), [3, 1, 2])
        XCTAssertEqual(service.limits, [3])
        XCTAssertFalse(model.hasMore)
    }

    func testTypedIDListSearchPagesLikeAnyOtherSearch() async {
        let service = GalleryFixture()
        let query = RelatedGallery.ids((1...400).reversed())
        service.results = [query: (1...75).map { post(Int64($0)) }]
        let model = PostsModel(service: service, sessionID: UUID(), query: query, blacklist: "", limit: 75)
        model.loadMore(); await model.waitForLoading()
        XCTAssertEqual(model.visiblePosts.map(\.id), Array(1...75), "A typed search keeps the server's order")
        XCTAssertEqual(service.limits, [75])
        XCTAssertTrue(model.hasMore, "More than one page of ids loads page by page")
    }

    func testChildGalleryKeepsTheOpenedPostAndSkipsBlacklistedSiblings() async {
        let service = GalleryFixture()
        var sibling = post(10); sibling.tags = ["general": ["cat"]]
        var opened = post(11); opened.tags = ["general": ["cat"]]
        service.results = ["parent:9 order:id": [sibling, opened, post(12)]]
        let model = PostsModel(service: service, sessionID: UUID(), query: "parent:9 order:id", blacklist: "cat", limit: RelatedGallery.pageLimit)
        model.singlePage = true
        let shown = await model.openGallery(at: 11)
        XCTAssertTrue(shown)
        XCTAssertEqual(model.visiblePosts.map(\.id), [11, 12])
        XCTAssertEqual(model.selectedID, 11)
        XCTAssertTrue(model.isBlocked(opened), "The opened post keeps its hidden overlay")
        XCTAssertEqual(service.limits, [320])
        XCTAssertFalse(model.hasMore, "Known children that fit one page need no second request")
    }

    func testGalleryWithoutTheOpenedPostReportsItForASingleOpen() async {
        let service = GalleryFixture()
        service.results = ["parent:9 order:id": [post(10)]]
        let model = PostsModel(service: service, sessionID: UUID(), query: "parent:9 order:id", blacklist: "", limit: RelatedGallery.pageLimit)
        let shown = await model.openGallery(at: 11)
        XCTAssertFalse(shown)
        XCTAssertNil(model.selectedID)
    }

    func testArtistRecommendationsLoadOncePerPostAndSessionWhileTheGalleryLives() async throws {
        let model = PostsModel(service: GalleryFixture(), sessionID: UUID(), query: "", blacklist: "", limit: 75)
        let requests = RequestLog(), session = UUID(), later = UUID()
        let fetch: @MainActor @Sendable (Int64) async throws -> [PostSummary] = { id in
            requests.ids.append(id)
            if id == 7 { throw NativeAPIError.transport }
            return [PostSummary(id: id + 100, previewURL: nil, sampleURL: nil, fileURL: nil, width: 1, height: 1, fileExtension: "png",
                                fileSize: 1, tags: [], rating: "s", uploaderID: 1, uploaderName: nil, createdAt: "",
                                score: 0, favoriteCount: 0, favorited: false, commentCount: 0, isDeleted: false, poolIDs: [])]
        }
        XCTAssertNil(model.cachedArtistRecommendations(for: 5, session: session))
        let first = try await model.artistRecommendations(for: 5, session: session, fetch: fetch)
        XCTAssertEqual(first.map(\.id), [105])
        XCTAssertEqual(model.cachedArtistRecommendations(for: 5, session: session)?.map(\.id), [105], "A revisited page shows the result at once")
        let again = try await model.artistRecommendations(for: 5, session: session, fetch: fetch)
        XCTAssertEqual(again.map(\.id), [105])
        _ = try await model.artistRecommendations(for: 6, session: session, fetch: fetch)
        XCTAssertNil(model.cachedArtistRecommendations(for: 5, session: later), "A new session loads again")
        _ = try await model.artistRecommendations(for: 5, session: later, fetch: fetch)
        do { _ = try await model.artistRecommendations(for: 7, session: session, fetch: fetch); XCTFail("expected failure") } catch {}
        XCTAssertNil(model.cachedArtistRecommendations(for: 7, session: session), "A failure is not kept")
        _ = try? await model.artistRecommendations(for: 7, session: session, fetch: fetch)
        XCTAssertEqual(requests.ids, [5, 6, 5, 7, 7])
    }

    func testDescriptionFoldsOnlyWhenMoreThanFourLinesWouldBeHidden() {
        let line: CGFloat = 22
        XCTAssertFalse(DescriptionFold.overflows(content: line * 19, line: line))
        XCTAssertTrue(DescriptionFold.overflows(content: line * 19 + 1, line: line))
        XCTAssertNil(DescriptionFold.height(content: line * 19, line: line, expanded: false))
        XCTAssertEqual(DescriptionFold.height(content: line * 40, line: line, expanded: false), line * 15)
        XCTAssertNil(DescriptionFold.height(content: line * 40, line: line, expanded: true))
    }

    func testArtistRecommendationsCrossTheBridgeInResultOrder() async throws {
        let body = """
        {"results":[{"post_id":12,"score":0.9},{"post_id":99},{"post_id":11}],
         "post_data":[
          {"id":11,"preview_url":"https://static.example/11.jpg","sample_url":null,"file_url":"file:///etc/11.png","width":10,"height":20,
           "file_ext":"png","size":300,"tags":"alpha cat","rating":"s","uploader_id":4,"uploader":"up","created_at":"2026-01-01",
           "score":5,"fav_count":6,"is_favorited":true,"comment_count":2,"flags":"","pools":"7 8"},
          {"id":12,"preview_url":null,"sample_url":"https://static.example/12s.jpg","file_url":null,"width":30,"height":40,
           "file_ext":"webm","size":900,"tags":"beta","rating":"e","uploader_id":5,"uploader":null,"created_at":"2026-01-02",
           "score":-1,"fav_count":0,"is_favorited":false,"comment_count":0,"flags":"deleted","pools":""}
         ]}
        """
        let server = try StubHTTPServer(body: Data(body.utf8))
        let port = try await server.start()
        defer { server.stop() }
        let api = NativeAPI(baseURL: "http://127.0.0.1:\(port)")
        defer { api.close() }
        let posts = try await api.artistRecommendations(postID: 5)
        XCTAssertEqual(server.paths.first, "/posts/5/similar/artist.json")
        XCTAssertEqual(posts.map(\.id), [12, 11])
        let first = try XCTUnwrap(posts.last)
        XCTAssertEqual(first.previewURL?.absoluteString, "https://static.example/11.jpg")
        XCTAssertNil(first.fileURL, "Only remote media URLs cross the bridge")
        XCTAssertEqual(first.tags, ["alpha", "cat"])
        XCTAssertEqual(first.poolIDs, [7, 8])
        XCTAssertTrue(first.favorited)
        XCTAssertEqual(first.width, 10); XCTAssertEqual(first.height, 20)
        XCTAssertTrue(posts[0].isDeleted)
        XCTAssertEqual(posts[0].sampleURL?.absoluteString, "https://static.example/12s.jpg")
        XCTAssertEqual(first.post.tags.values.flatMap { $0 }, ["alpha", "cat"], "The blacklist projection keeps the flat tags")
    }

    private func post(_ id: Int64) -> Post { Post(id: id, previewURL: nil, fileURL: nil, mediaVariants: []) }
    private func summary(_ id: Int64, tags: [String]) -> PostSummary {
        PostSummary(id: id, previewURL: nil, sampleURL: nil, fileURL: nil, width: 1, height: 1, fileExtension: "png",
                    fileSize: 1, tags: tags, rating: "s", uploaderID: 1, uploaderName: nil, createdAt: "",
                    score: 0, favoriteCount: 0, favorited: false, commentCount: 0, isDeleted: false, poolIDs: [])
    }
}

@MainActor private final class RequestLog { var ids: [Int64] = [] }

@MainActor private final class GalleryFixture: PostServing {
    var results: [String: [Post]] = [:]
    var limits: [Int] = []
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
        limits.append(limit)
        let values = page == 1 ? results[query["tags"] ?? ""] ?? [] : []
        return PostPage(posts: values, page: page, rawCount: values.count)
    }
    func post(id: Int64) async throws -> Post { Post(id: id, previewURL: nil, fileURL: nil, mediaVariants: []) }
}

/// A loopback HTTP responder that answers every request with one JSON body.
private final class StubHTTPServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "e1547.tests.stub-http")
    private let body: Data
    private let lock = NSLock()
    private var recorded: [String] = []
    var paths: [String] { lock.withLock { recorded } }

    init(body: Data) throws {
        self.body = body
        listener = try NWListener(using: .tcp, on: .any)
    }

    func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        let started = LockedFlag()
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    if started.set(), let port = listener.port?.rawValue { continuation.resume(returning: port) }
                case .failed(let error):
                    if started.set() { continuation.resume(throwing: error) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            guard let self else { connection.cancel(); return }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let target = request.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            self.lock.withLock { self.recorded.append(String(target.split(separator: "?").first ?? "")) }
            var response = Data("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(self.body.count)\r\nConnection: close\r\n\r\n".utf8)
            response.append(self.body)
            connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    /// Returns true only for the first caller.
    func set() -> Bool { lock.withLock { defer { value = true }; return !value } }
}
