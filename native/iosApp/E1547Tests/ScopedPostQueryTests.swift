import XCTest
@testable import E1547

@MainActor final class ScopedPostQueryTests: XCTestCase {
    func testTimelineFiltersRemainOutsideTheMandatoryFollowGroupAndPageOneResetsExhaustion() async throws {
        let service = ScopedQueryFixture()
        service.responses = [page([1]), page([]), page([2])]
        let timeline = TimelinePosts(records: records(), service: service)
        let query = ["tags": "rating:s ~cat ~dog order:score", "commit": "Search"]
        let first = try await timeline.posts(page: 1, limit: 75, query: query)
        let exhausted = try await timeline.posts(page: 2, limit: 75, query: query)
        let fresh = try await timeline.posts(page: 1, limit: 75, query: query)
        XCTAssertEqual(first.posts.map(\.id), [1]); XCTAssertEqual(exhausted.rawCount, 0)
        XCTAssertEqual(fresh.posts.map(\.id), [2])
        XCTAssertEqual(service.requests.map(\.page), [1, 2, 1])
        XCTAssertTrue(service.requests.allSatisfy { $0.query == ["tags": "( ~alpha ~beta ) rating:s ~cat ~dog order:score", "commit": "Search"] })
    }
    func testEmptyTimelineFilterKeepsTheExistingBatchRequestUnchanged() async throws {
        let service = ScopedQueryFixture(); service.responses = [page([1]), page([2])]
        let timeline = TimelinePosts(records: records(), service: service)
        _ = try await timeline.posts(page: 1, limit: 75, query: [:])
        _ = try await timeline.posts(page: 1, limit: 75, query: ["tags": " \n"])
        XCTAssertEqual(service.requests.map(\.query), [["tags": "~alpha ~beta"], ["tags": "~alpha ~beta"]])
    }
    func testOrderedPoolPreservesCallerFiltersAndRejectsRecordsOutsideItsIDChunk() async throws {
        let service = ScopedQueryFixture(); service.responses = [page([999, 3, 7]), page([8, 9]), page([7])]
        let pool = NativePool(id: 9, name: "fixture", description: "", postIDs: [7, 3, 9], postCount: 3, active: true, createdAt: "", updatedAt: nil)
        let ordered = OrderedPoolPosts(pool: pool, service: service)
        let query = ["tags": "pool:9 order:pool rating:s -cat pool:99 order:score ( pool:9 dog )", "commit": "Search"]
        let first = try await ordered.posts(page: 1, limit: 2, query: query)
        let second = try await ordered.posts(page: 2, limit: 2, query: query)
        XCTAssertEqual(first.posts.map(\.id), [7, 3]); XCTAssertEqual(first.rawCount, 2)
        XCTAssertEqual(second.posts.map(\.id), [9]); XCTAssertEqual(second.rawCount, 1)
        XCTAssertEqual(service.requests[0].query, ["tags": "id:7,3 rating:s -cat pool:99 order:score ( pool:9 dog )", "commit": "Search"])
        XCTAssertEqual(service.requests[1].query["tags"], "id:9 rating:s -cat pool:99 order:score ( pool:9 dog )")
        XCTAssertEqual(service.requests.map(\.limit), [2, 1])
        _ = try await ordered.posts(page: 1, limit: 2, query: ["tags": "pool:9 order:pool"])
        XCTAssertEqual(service.requests.last?.query, ["tags": "id:7,3"], "The existing pool-order request remains unchanged without caller filters")
    }
    private func records() -> [SavedExpression] {
        let identity = UUID()
        return ["alpha", "beta"].map {
            SavedExpression(id: UUID(), identityID: identity, expression: $0, title: nil, alias: nil, kind: .update,
                            latestPostID: nil, unseenCount: nil, thumbnail: nil, updatedAt: nil)
        }
    }
    private func page(_ ids: [Int64]) -> PostPage {
        PostPage(posts: ids.map { Post(id: $0, previewURL: nil, fileURL: nil, mediaVariants: []) }, page: 1, rawCount: ids.count)
    }
}

@MainActor private final class ScopedQueryFixture: PostServing {
    struct Request { let page: Int; let limit: Int; let query: [String: String] }
    var requests: [Request] = []
    var responses: [PostPage] = []
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
        requests.append(Request(page: page, limit: limit, query: query))
        return responses.isEmpty ? PostPage(posts: [], page: page, rawCount: 0) : responses.removeFirst()
    }
    func post(id: Int64) async throws -> Post { Post(id: id, previewURL: nil, fileURL: nil, mediaVariants: []) }
}
