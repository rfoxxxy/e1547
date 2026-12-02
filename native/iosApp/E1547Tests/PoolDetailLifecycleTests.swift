import XCTest
@testable import E1547

@MainActor final class PoolDetailLifecycleTests: XCTestCase {
    func testReturningFromPostKeepsTheSamePoolPagesSelectionAndTemporaryExceptions() async throws {
        let service = PoolDetailFixture(), generation = UUID(), detail = PoolDetailModel(id: 9)
        await detail.load(service: service, generation: generation, blacklist: "", pageSize: 2)
        let model = try XCTUnwrap(detail.posts)
        await model.waitForLoading()
        model.loadMore(); await model.waitForLoading()
        model.selectedID = 3; model.allowedPosts = [7]; model.allowedRules = ["temporary"]
        let revision = model.revision, nextPage = model.nextPage, queries = service.postQueries
        // SwiftUI starts .task again after the child gallery is popped.
        await detail.load(service: service, generation: generation, blacklist: "", pageSize: 2)
        XCTAssertTrue(detail.posts === model)
        XCTAssertEqual(service.poolReads, 1)
        XCTAssertEqual(service.postQueries, queries)
        XCTAssertEqual(model.posts.map(\.id), [7, 3, 9, 1])
        XCTAssertEqual(model.selectedID, 3); XCTAssertEqual(model.nextPage, nextPage)
        XCTAssertEqual(model.revision, revision)
        XCTAssertEqual(model.allowedPosts, [7]); XCTAssertEqual(model.allowedRules, ["temporary"])
    }

    func testInitialNewestLoadsOnceAndOrderChangePreservesPageFilter() async throws {
        let service = PoolDetailFixture(), generation = UUID(), detail = PoolDetailModel(id: 9, initialNewest: true)
        let blacklist = "id:7\nid:3"
        await detail.load(service: service, generation: generation, blacklist: blacklist, pageSize: 2)
        let newest = try XCTUnwrap(detail.posts); await newest.waitForLoading()
        newest.allowedRules = ["id:7"]; newest.allowedPosts = [3]; newest.selectedID = 7
        XCTAssertFalse(detail.poolOrder)
        XCTAssertEqual(service.postQueries, ["pool:9 order:new"])
        detail.setPoolOrder(false, service: service, generation: generation, blacklist: blacklist, pageSize: 2)
        XCTAssertTrue(detail.posts === newest)
        detail.setPoolOrder(true, service: service, generation: generation, blacklist: blacklist, pageSize: 2)
        let ordered = try XCTUnwrap(detail.posts); await ordered.waitForLoading()
        XCTAssertTrue(ordered === newest)
        XCTAssertEqual(ordered.allowedRules, ["id:7"]); XCTAssertEqual(ordered.allowedPosts, [3])
        XCTAssertNil(ordered.selectedID)
        XCTAssertEqual(service.poolReads, 1, "Changing order reuses the known pool's IDs")
        XCTAssertEqual(service.postQueries, ["pool:9 order:new", "id:7,3"])
        XCTAssertEqual(ordered.posts.map(\.id), [7, 3])
        XCTAssertEqual(ordered.visiblePosts.map(\.id), [7, 3])
        detail.setPoolOrder(true, service: service, generation: generation, blacklist: blacklist, pageSize: 2)
        XCTAssertTrue(detail.posts === ordered)
    }

    func testNewAccountGenerationStartsPoolWithFreshFilter() async throws {
        let service = PoolDetailFixture(), detail = PoolDetailModel(id: 9)
        await detail.load(service: service, generation: UUID(), blacklist: "id:7", pageSize: 2)
        let previous = try XCTUnwrap(detail.posts); await previous.waitForLoading()
        previous.allowedRules = ["id:7"]; previous.allowedPosts = [7]
        previous.showBlocked = true; previous.blacklistEnabled = false

        await detail.load(service: service, generation: UUID(), blacklist: "id:7", pageSize: 2)

        let current = try XCTUnwrap(detail.posts); await current.waitForLoading()
        XCTAssertFalse(current === previous)
        XCTAssertTrue(current.allowedRules.isEmpty); XCTAssertTrue(current.allowedPosts.isEmpty)
        XCTAssertFalse(current.showBlocked); XCTAssertTrue(current.blacklistEnabled)
        XCTAssertEqual(current.visiblePosts.map(\.id), [3])
    }

    func testMetadataFailureCanRetryWithoutPretendingTheRouteIsAlreadyLoaded() async throws {
        let service = PoolDetailFixture(), generation = UUID(), detail = PoolDetailModel(id: 9)
        service.failNextMetadata = true
        await detail.load(service: service, generation: generation, blacklist: "", pageSize: 2)
        XCTAssertEqual(detail.error, .transport); XCTAssertNil(detail.posts)
        await detail.load(service: service, generation: generation, blacklist: "", pageSize: 2)
        let model = try XCTUnwrap(detail.posts); await model.waitForLoading()
        XCTAssertEqual(service.poolReads, 2); XCTAssertNil(detail.error)
        XCTAssertEqual(model.posts.map(\.id), [7, 3])
    }

    func testAccountGenerationInvalidationRejectsLateOldPoolMetadata() async throws {
        let previous = PoolDetailFixture(), current = PoolDetailFixture(name: "current_owner")
        let detail = PoolDetailModel(id: 9), oldGeneration = UUID(), newGeneration = UUID()
        previous.holdNextMetadata = true
        let oldLoad = Task { await detail.load(service: previous, generation: oldGeneration, blacklist: "", pageSize: 2) }
        await previous.waitUntilMetadataHeld()
        detail.invalidate()
        await detail.load(service: current, generation: newGeneration, blacklist: "", pageSize: 2)
        let currentModel = try XCTUnwrap(detail.posts); await currentModel.waitForLoading()
        previous.releaseMetadata(); await oldLoad.value
        XCTAssertEqual(detail.generation, newGeneration)
        XCTAssertEqual(detail.pool?.name, "current_owner")
        XCTAssertTrue(detail.posts === currentModel)
        XCTAssertTrue(previous.postQueries.isEmpty)
        XCTAssertNil(detail.error)
    }

    func testCancelledInitialAppearanceCanLoadOnReturnWithoutPublishingAnError() async throws {
        let service = PoolDetailFixture(), generation = UUID(), detail = PoolDetailModel(id: 9)
        service.holdNextMetadata = true
        let first = Task { await detail.load(service: service, generation: generation, blacklist: "", pageSize: 2) }
        await service.waitUntilMetadataHeld()
        first.cancel(); service.releaseMetadata(); await first.value
        XCTAssertNil(detail.posts); XCTAssertNil(detail.error)
        await detail.load(service: service, generation: generation, blacklist: "", pageSize: 2)
        let model = try XCTUnwrap(detail.posts); await model.waitForLoading()
        XCTAssertEqual(service.poolReads, 2); XCTAssertEqual(model.posts.map(\.id), [7, 3])
    }
}

@MainActor private final class PoolDetailFixture: PoolServing, PostServing {
    let value: NativePool
    var poolReads = 0
    var postQueries: [String] = []
    var failNextMetadata = false
    var holdNextMetadata = false
    private var held: CheckedContinuation<NativePool, Never>?
    private var waitingForHeld: CheckedContinuation<Void, Never>?
    init(name: String = "fixture_pool") {
        value = NativePool(id: 9, name: name, description: "", postIDs: [7, 3, 9, 1], postCount: 4,
                           active: true, createdAt: "", updatedAt: nil)
    }
    func pool(id: Int64) async throws -> NativePool {
        poolReads += 1
        if failNextMetadata { failNextMetadata = false; throw NativeAPIError.transport }
        if holdNextMetadata {
            holdNextMetadata = false
            return await withCheckedContinuation { continuation in
                held = continuation; waitingForHeld?.resume(); waitingForHeld = nil
            }
        }
        return value
    }
    func pools(page: Int, limit: Int, query: [String: String]) async throws -> [NativePool] { [] }
    func waitUntilMetadataHeld() async {
        if held != nil { return }
        await withCheckedContinuation { waitingForHeld = $0 }
    }
    func releaseMetadata() { held?.resume(returning: value); held = nil }
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
        let tags = query["tags"] ?? ""; postQueries.append(tags)
        let ids: [Int64]
        if tags.hasPrefix("id:") { ids = Array(tags.dropFirst(3).split(separator: ",").compactMap { Int64($0) }.reversed()) }
        else { ids = Array(value.postIDs.sorted(by: >).dropFirst((page - 1) * limit).prefix(limit)) }
        let posts = ids.map { Post(id: $0, previewURL: nil, fileURL: nil, mediaVariants: []) }
        return PostPage(posts: posts, page: page, rawCount: posts.count)
    }
    func post(id: Int64) async throws -> Post { Post(id: id, previewURL: nil, fileURL: nil, mediaVariants: []) }
}
