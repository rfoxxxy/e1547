import XCTest
@testable import E1547

@MainActor final class RefreshNoteTests: XCTestCase {
    private final class Service: PostServing {
        var pages: [Int: [Int64]] = [:]
        var fails = false
        var hold = false
        var held: CheckedContinuation<Void, Never>?
        func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
            if hold { hold = false; await withCheckedContinuation { held = $0 } }
            if fails { throw NativeAPIError.transport }
            let ids = pages[page] ?? []
            return PostPage(posts: ids.map { Post(id: $0, previewURL: nil, fileURL: nil, mediaVariants: []) }, page: page, rawCount: ids.count)
        }
        func post(id: Int64) async throws -> Post { throw NativeAPIError.invalidPayload }
    }

    func testTheNoteComparesTheFirstPageOrReportsFailure() {
        XCTAssertEqual(PostRefreshNote.after(before: [1, 2], after: [1, 2], failed: false), .upToDate)
        XCTAssertNil(PostRefreshNote.after(before: [1, 2], after: [3, 1, 2], failed: false))
        XCTAssertNil(PostRefreshNote.after(before: nil, after: [1, 2], failed: false), "Nothing was shown before")
        XCTAssertEqual(PostRefreshNote.after(before: [1, 2], after: [1, 2], failed: true), .failed)
        XCTAssertEqual(PostRefreshNote.after(before: nil, after: nil, failed: true), .failed)
        XCTAssertEqual(PostRefreshNote.visible, .milliseconds(1400))
    }

    func testAPulledRefreshReportsItsNote() async {
        let service = Service()
        service.pages = [1: [3, 2, 1], 2: [0]]
        let model = PostsModel(service: service, sessionID: UUID(), query: "", blacklist: "", limit: 3)
        model.loadMore(); await model.waitForLoading()
        model.loadMore(); await model.waitForLoading()
        let same = await model.refresh()
        XCTAssertEqual(same, .upToDate)
        service.pages[1] = [4, 3, 2]
        let changed = await model.refresh()
        XCTAssertNil(changed)
        service.fails = true
        let failed = await model.refresh()
        XCTAssertEqual(failed, .failed)
        service.fails = false
        let recovered = await model.refresh()
        XCTAssertNil(recovered, "A failed refresh shows nothing to compare with")
    }

    func testASupersededRefreshHasNoNote() async {
        let service = Service()
        service.pages = [1: [1]]
        let model = PostsModel(service: service, sessionID: UUID(), query: "", blacklist: "", limit: 3)
        model.loadMore(); await model.waitForLoading()
        service.hold = true
        let refresh = Task { await model.refresh() }
        while service.held == nil { await Task.yield() }
        model.search("other")
        service.held?.resume(); service.held = nil
        let superseded = await refresh.value
        XCTAssertNil(superseded)
    }
}
