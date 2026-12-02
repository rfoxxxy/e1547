import XCTest
@testable import E1547

@MainActor final class PoolCoverTests: XCTestCase {
    private final class Service: PoolServing, PostServing {
        var pages: [Int: [NativePool]] = [:]
        var posts: [Post] = []
        var postQueries: [(limit: Int, tags: String)] = []
        func pool(id: Int64) async throws -> NativePool { throw NativeAPIError.invalidPayload }
        func pools(page: Int, limit: Int, query: [String: String]) async throws -> [NativePool] { pages[page] ?? [] }
        func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
            postQueries.append((limit, query["tags"] ?? ""))
            return PostPage(posts: posts, page: page, rawCount: posts.count)
        }
        func post(id: Int64) async throws -> Post { throw NativeAPIError.invalidPayload }
    }

    private func pool(_ id: Int64, _ posts: [Int64]) -> NativePool {
        NativePool(id: id, name: "pool_\(id)", description: "", postIDs: posts, postCount: posts.count,
                   active: true, createdAt: "", updatedAt: nil)
    }
    private func post(_ id: Int64, tags: [String] = [], deleted: Bool = false) -> Post {
        var post = Post(id: id, previewURL: URL(string: "https://static.example/\(id).jpg"), fileURL: nil, mediaVariants: [])
        post.tags = ["general": tags]; post.isDeleted = deleted
        return post
    }

    func testCoversAreEachPoolsFirstPostIncludingHiddenOnes() {
        let pools = [pool(1, [10, 11]), pool(2, []), pool(3, [12]), pool(4, [10])]
        XCTAssertEqual(PoolCovers.coverIDs(pools), [10, 12])
        XCTAssertEqual(PoolCovers.coverIDs(pools, known: [10]), [12])
        XCTAssertEqual(PoolCovers.query([10, 12]), "id:10,12 status:any")
    }

    func testCoverIsEmptyBlockedOrTheFirstPost() {
        let posts: [Int64: Post] = [10: post(10, tags: ["cat"]), 12: post(12, tags: ["dog"]), 13: post(13, deleted: true)]
        XCTAssertEqual(PoolCovers.cover(for: pool(1, []), posts: posts, blacklist: "cat"), .empty)
        XCTAssertEqual(PoolCovers.cover(for: pool(1, [11, 12]), posts: posts, blacklist: "cat"), .empty, "Not fetched yet")
        XCTAssertEqual(PoolCovers.cover(for: pool(1, [10, 12]), posts: posts, blacklist: "cat"), .blocked)
        XCTAssertEqual(PoolCovers.cover(for: pool(1, [10, 12]), posts: posts, blacklist: ""), .image(posts[10]!))
        XCTAssertEqual(PoolCovers.cover(for: pool(1, [12]), posts: posts, blacklist: "cat"), .image(posts[12]!))
        XCTAssertEqual(PoolCovers.cover(for: pool(1, [13]), posts: posts, blacklist: "cat"), .image(posts[13]!),
                       "A deleted first post is still the cover")
    }

    func testCompactCardsUseHalfThePostColumns() {
        XCTAssertEqual(PoolCovers.columns(width: 402, tileWidth: 140), 2, "2 post columns -> 1, at least 2")
        XCTAssertEqual(PoolCovers.columns(width: 402, tileWidth: 80), 3, "5 post columns -> 2.5 rounds up")
        XCTAssertEqual(PoolCovers.columns(width: 1366, tileWidth: 80), 8, "17 post columns -> 8.5, at most 8")
        XCTAssertEqual(PoolCovers.columns(width: 0, tileWidth: 140), 2)
    }

    func testEachPageFetchesItsCoversInOneRequest() async throws {
        let service = Service()
        service.pages = [1: [pool(1, [10, 11]), pool(2, [])], 2: [pool(3, [12]), pool(4, [10])]]
        service.posts = [post(10), post(12)]
        let model = PoolsModel(service: service, covers: service)
        model.search([:]); await model.waitForLoading()
        XCTAssertEqual(service.postQueries.map(\.tags), ["id:10 status:any"])
        XCTAssertEqual(service.postQueries.map(\.limit), [1])
        XCTAssertEqual(model.covers[10]?.id, 10)
        model.loadMore(); await model.waitForLoading()
        XCTAssertEqual(service.postQueries.map(\.tags), ["id:10 status:any", "id:12 status:any"], "Known covers are not fetched again")
        XCTAssertEqual(Set(model.covers.keys), [10, 12])
    }

    func testHistoryThumbnailsUseTheCoverRule() {
        let pools = (1...6).map { pool(Int64($0), [Int64($0 * 10)]) }
        XCTAssertEqual(PoolCovers.thumbnailIDs(pools), [10, 20, 30, 40])
        XCTAssertEqual(PoolCovers.query(PoolCovers.thumbnailIDs(pools)), "id:10,20,30,40 status:any")
        XCTAssertEqual(PoolCovers.thumbnailIDs([pool(1, []), pool(2, [10]), pool(3, [10])]), [10])
    }
}
