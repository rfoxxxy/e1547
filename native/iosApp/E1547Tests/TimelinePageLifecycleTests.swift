import XCTest
@testable import E1547

@MainActor final class TimelinePageLifecycleTests: XCTestCase {
    func testChangedFollowGroupsReplaceSourceAndPreservePageFilter() async throws {
        let identity = Identity(id: UUID(), host: "https://fixture.test", username: "reader"), generation = UUID()
        let first = TimelinePageFixture(ids: [1, 3]), second = TimelinePageFixture(ids: [2, 4])
        let originalRecords = records("alpha", identity: identity), nextRecords = records("beta", identity: identity)
        let original = TimelinePageLifecycle.configure(model: nil, previousIdentity: nil, identity: identity,
            previousGroups: [], records: originalRecords, service: first, generation: generation,
            query: "", blacklist: "id:1\nid:2", pageSize: 75)
        await original.waitForLoading()
        original.search("rating:s"); await original.waitForLoading()
        original.allowedRules = ["id:1"]; original.allowedPosts = [2]; original.selectedID = 1

        let updated = TimelinePageLifecycle.configure(model: original, previousIdentity: identity, identity: identity,
            previousGroups: FollowLogic.timelineGroups(originalRecords), records: nextRecords, service: second, generation: generation,
            query: "rating:s", blacklist: "id:1\nid:2", pageSize: 75)
        await updated.waitForLoading()

        XCTAssertTrue(updated === original)
        XCTAssertEqual(updated.allowedRules, ["id:1"]); XCTAssertEqual(updated.allowedPosts, [2])
        XCTAssertEqual(updated.query, "rating:s"); XCTAssertNil(updated.selectedID)
        XCTAssertEqual(updated.visiblePosts.map(\.id), [2, 4])
        XCTAssertEqual(second.queries, ["( ~beta ) rating:s"], "Source replacement must adopt new groups, not reconnect the old wrapper")
    }

    func testChangedOwnerCreatesFreshTimelinePageWithNoExceptions() async throws {
        let firstOwner = Identity(id: UUID(), host: "https://fixture.test", username: "first")
        let secondOwner = Identity(id: UUID(), host: "https://fixture.test", username: "second")
        let service = TimelinePageFixture(ids: [1, 2]), firstRecords = records("alpha", identity: firstOwner)
        let original = TimelinePageLifecycle.configure(model: nil, previousIdentity: nil, identity: firstOwner,
            previousGroups: [], records: firstRecords, service: service, generation: UUID(),
            query: "", blacklist: "id:1", pageSize: 75)
        await original.waitForLoading()
        original.search("rating:s"); await original.waitForLoading()
        original.allowedRules = ["id:1"]; original.allowedPosts = [1]
        original.blacklistEnabled = false; original.showBlocked = true
        let generation = UUID()

        let current = TimelinePageLifecycle.configure(model: original, previousIdentity: firstOwner, identity: secondOwner,
            previousGroups: FollowLogic.timelineGroups(firstRecords), records: records("alpha", identity: secondOwner),
            service: service, generation: generation, query: original.query, blacklist: "id:1", pageSize: 75)
        await current.waitForLoading()

        XCTAssertFalse(current === original); XCTAssertEqual(current.sessionID, generation)
        XCTAssertEqual(current.query, "")
        XCTAssertTrue(current.allowedRules.isEmpty); XCTAssertTrue(current.allowedPosts.isEmpty)
        XCTAssertTrue(current.blacklistEnabled); XCTAssertFalse(current.showBlocked)
        XCTAssertEqual(current.visiblePosts.map(\.id), [2])
    }

    private func records(_ tag: String, identity: Identity) -> [SavedExpression] {
        [SavedExpression(id: UUID(), identityID: identity.id, expression: tag, title: nil, alias: nil, kind: .update,
                         latestPostID: nil, unseenCount: nil, thumbnail: nil, updatedAt: nil)]
    }
}

@MainActor private final class TimelinePageFixture: PostServing {
    let ids: [Int64]
    var queries: [String] = []
    init(ids: [Int64]) { self.ids = ids }
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
        queries.append(query["tags"] ?? "")
        let posts = page == 1 ? ids.map { Post(id: $0, previewURL: nil, fileURL: nil, mediaVariants: []) } : []
        return PostPage(posts: posts, page: page, rawCount: posts.count)
    }
    func post(id: Int64) async throws -> Post { Post(id: id, previewURL: nil, fileURL: nil, mediaVariants: []) }
}
