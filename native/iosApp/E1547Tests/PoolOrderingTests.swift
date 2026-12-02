import XCTest
@testable import E1547

@MainActor final class PoolOrderingTests: XCTestCase {
    func testPoolOrderMissingIDsAndAPIMaximumChunks() async throws {
        let service = PoolPostFixture()
        let ids = Array((1...700).reversed()).map(Int64.init)
        let pool = NativePool(id: 1, name: "pool", description: "", postIDs: ids, postCount: ids.count, active: true, createdAt: "", updatedAt: nil)
        let reader = OrderedPoolPosts(pool: pool, service: service)
        let first = try await reader.posts(page: 1, limit: 350, query: [:])
        XCTAssertEqual(service.sizes, [320, 30])
        XCTAssertEqual(first.rawCount, 350)
        XCTAssertEqual(first.posts.map(\.id), Array(ids.prefix(350)).filter { $0 != 500 })
        let second = try await reader.posts(page: 2, limit: 350, query: [:])
        XCTAssertEqual(second.posts.map(\.id), Array(ids.suffix(350)))
        let empty = try await reader.posts(page: 3, limit: 350, query: [:])
        XCTAssertTrue(empty.posts.isEmpty); XCTAssertEqual(empty.rawCount, 0)
    }
    func testEntireMissingChunkDoesNotEndPagination() async throws {
        let service = PoolPostFixture(); service.missingAll = true
        let pool = NativePool(id: 1, name: "pool", description: "", postIDs: [1, 2, 3], postCount: 3, active: true, createdAt: "", updatedAt: nil)
        let reader = OrderedPoolPosts(pool: pool, service: service)
        let page = try await reader.posts(page: 1, limit: 2, query: [:])
        XCTAssertTrue(page.posts.isEmpty); XCTAssertEqual(page.rawCount, 2)
        service.missingAll = false
        let next = try await reader.posts(page: 2, limit: 2, query: [:])
        XCTAssertEqual(next.posts.map(\.id), [3])
    }
    func testRecoveredTransportKeepsPoolOrderAndPageBoundary() async throws {
        let original = PoolPostFixture(), recovered = PoolPostFixture()
        let pool = NativePool(id: 1, name: "pool", description: "", postIDs: [7, 3, 9, 1], postCount: 4, active: true, createdAt: "", updatedAt: nil)
        let model = PostsModel(service: OrderedPoolPosts(pool: pool, service: original), sessionID: UUID(), query: "", blacklist: "", limit: 2)
        model.loadMore(); await model.waitForLoading()
        model.selectedID = 3
        model.reconnect(service: recovered, sessionID: UUID(), blacklist: "")
        model.loadMore(); await model.waitForLoading()
        XCTAssertEqual(model.posts.map(\.id), [7, 3, 9, 1])
        XCTAssertEqual(original.sizes, [2]); XCTAssertEqual(recovered.sizes, [2])
        XCTAssertEqual(model.selectedID, 3)
    }
}

@MainActor private final class PoolPostFixture: PostServing {
    var sizes: [Int] = []
    var missingAll = false
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
        sizes.append(limit)
        let ids = String((query["tags"] ?? "").dropFirst(3)).split(separator: ",").compactMap { Int64($0) }
        let posts = missingAll ? [] : ids.reversed().filter { $0 != 500 }.map { Post(id: $0, previewURL: nil, fileURL: nil, mediaVariants: []) }
        return PostPage(posts: posts, page: 1, rawCount: posts.count)
    }
    func post(id: Int64) async throws -> Post { Post(id: id, previewURL: nil, fileURL: nil, mediaVariants: []) }
}
