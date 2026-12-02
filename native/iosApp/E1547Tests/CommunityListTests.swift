import XCTest
@testable import E1547

@MainActor final class CommunityListTests: XCTestCase {
    func testHiddenAndShortPagesUseRawPageTermination() async throws {
        let fixture = CommunityPages()
        let model = CommunityListModel<NativeComment>(fetch: { await fixture.page($0) }, permits: { $0.creatorID != 99 })
        model.loadMore(); try await wait(model)
        XCTAssertEqual(fixture.requested, [1, 2])
        XCTAssertEqual(model.visible.map(\.id), [2])
        XCTAssertTrue(model.hasMore)
        model.loadMore(); try await wait(model)
        XCTAssertEqual(fixture.requested, [1, 2, 3]); XCTAssertFalse(model.hasMore)
    }
    func testEachFetchedPageIsHandedOnForPerPageLoads() async throws {
        let fixture = CommunityPages()
        let model = CommunityListModel<NativeComment>(fetch: { await fixture.page($0) }, permits: { $0.creatorID != 99 })
        var pages: [[Int64]] = []
        model.pageLoaded = { pages.append($0.map(\.creatorID)) }
        model.loadMore(); try await wait(model)
        XCTAssertEqual(pages, [[99], [42]], "Hidden rows' authors are included, empty pages are not")
        await model.refresh()
        XCTAssertEqual(pages, [[99], [42], [99], [42]], "A refresh hands its pages on again")
    }
    func testEditRollbackRestoresBodyAndKeepsPaginationErrorSeparate() async throws {
        let fixture = CommunityPages()
        let model = CommunityListModel<NativeComment>(fetch: { await fixture.page($0) })
        model.loadMore(); try await wait(model)
        let before = try XCTUnwrap(model.items.first)
        var changed = before; changed.body = "unsaved edit"
        do { try await model.mutate(id: before.id, optimistic: changed) { throw NativeAPIError.http(status: 403) }; XCTFail("Expected rejection") }
        catch { }
        XCTAssertEqual(model.items.first, before)
        XCTAssertNil(model.error); XCTAssertEqual(model.operationError, .http(status: 403))
        XCTAssertTrue(model.busy.isEmpty)
    }
    func testCancelledPageCannotPublishAfterOwnedModelCloses() async throws {
        let fixture = CommunityPages(); fixture.delayed = true
        let model = CommunityListModel<NativeComment>(fetch: { await fixture.page($0) })
        model.loadMore()
        while fixture.requested.isEmpty { await Task.yield() }
        model.cancel()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(model.items.isEmpty); XCTAssertFalse(model.loading)
    }
    private func wait(_ model: CommunityListModel<NativeComment>) async throws {
        let until = ContinuousClock.now + .seconds(3)
        while model.loading, ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(model.loading)
    }
}

@MainActor private final class CommunityPages {
    var requested: [Int] = []
    var delayed = false
    func page(_ page: Int) async -> [NativeComment] {
        requested.append(page)
        if delayed { await withCheckedContinuation { continuation in DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { continuation.resume() } } }
        guard page < 3 else { return [] }
        return [NativeComment(id: Int64(page), postID: 1000, body: "body", creatorID: page == 1 ? 99 : 42, creatorName: "reader", createdAt: "", updatedAt: nil, score: 0, vote: nil, warning: nil, hidden: false)]
    }
}
