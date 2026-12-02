import XCTest
@testable import E1547

@MainActor final class UserProfileLifecycleTests: XCTestCase {
    func testPostReturnPreservesBothSectionsAndTheirLoadedPages() async throws {
        let service = ProfileLifecycleFixture(), detail = UserProfileModel(lookup: "42"), generation = UUID()
        let loaded = await detail.load(service: service, generation: generation, section: "favorites", blacklist: "", pageSize: 2)
        XCTAssertTrue(loaded)
        let favorites = try XCTUnwrap(detail.favorites), uploads = try XCTUnwrap(detail.uploads)
        await favorites.waitForLoading(); favorites.loadMore(); await favorites.waitForLoading()
        detail.loadSection("uploads"); await uploads.waitForLoading()
        uploads.selectedID = 201; uploads.allowedPosts = [201]; uploads.allowedRules = ["temporary"]
        let revision = uploads.revision, queries = service.queries
        let reloaded = await detail.load(service: service, generation: generation, section: "uploads", blacklist: "", pageSize: 2)
        XCTAssertFalse(reloaded)
        XCTAssertEqual(service.userReads, ["42"])
        XCTAssertEqual(service.queries, queries)
        XCTAssertTrue(detail.favorites === favorites); XCTAssertTrue(detail.uploads === uploads)
        XCTAssertEqual(favorites.posts.map(\.id), [101, 102, 103, 104])
        XCTAssertEqual(uploads.posts.map(\.id), [201, 202])
        XCTAssertEqual(uploads.selectedID, 201); XCTAssertEqual(uploads.revision, revision)
        XCTAssertEqual(uploads.allowedPosts, [201]); XCTAssertEqual(uploads.allowedRules, ["temporary"])
        detail.loadSection("favorites"); detail.loadSection("uploads"); detail.loadSection("about")
        XCTAssertEqual(service.queries, queries, "Returning to a loaded section must not fetch a page on its own")
    }

    func testSectionBoundariesUseResolvedNameAndExplicitRefreshAndSearchStillWork() async throws {
        let service = ProfileLifecycleFixture(), detail = UserProfileModel(lookup: "42"), generation = UUID()
        await detail.load(service: service, generation: generation, section: "about", blacklist: "", pageSize: 2)
        XCTAssertTrue(service.queries.isEmpty)
        let favorites = try XCTUnwrap(detail.favorites), uploads = try XCTUnwrap(detail.uploads)
        XCTAssertEqual(favorites.query, "fav:reader"); XCTAssertEqual(uploads.query, "user:reader")
        XCTAssertFalse(favorites.favoriteBypass, "Another profile's favorites retain the existing blacklist policy")
        detail.loadSection("uploads"); await uploads.waitForLoading()
        await uploads.refresh()
        uploads.search("user:reader order:score"); await uploads.waitForLoading()
        await detail.load(service: service, generation: generation, section: "uploads", blacklist: "", pageSize: 2)
        XCTAssertEqual(uploads.query, "user:reader order:score", "A return must not replace the caller's selected query or order")
        XCTAssertEqual(service.queries, ["user:reader", "user:reader", "user:reader order:score"])
        XCTAssertEqual(service.userReads, ["42"])
        detail.loadSection("favorites"); await favorites.waitForLoading()
        XCTAssertEqual(service.queries.last, "fav:reader")
    }

    func testFailedProfileMetadataCanRetryAndCancelledReadDoesNotPublishError() async throws {
        let service = ProfileLifecycleFixture(), detail = UserProfileModel(lookup: "42"), generation = UUID()
        service.failNextUser = true
        await detail.load(service: service, generation: generation, section: "favorites", blacklist: "", pageSize: 2)
        XCTAssertEqual(detail.error, .transport); XCTAssertNil(detail.user)
        service.holdNextUser = true
        let canceled = Task { await detail.load(service: service, generation: generation, section: "favorites", blacklist: "", pageSize: 2) }
        await service.waitUntilHeld()
        canceled.cancel(); service.release(); _ = await canceled.value
        XCTAssertNil(detail.error); XCTAssertNil(detail.user); XCTAssertNil(detail.favorites)
        let loaded = await detail.load(service: service, generation: generation, section: "favorites", blacklist: "", pageSize: 2)
        XCTAssertTrue(loaded)
        await detail.favorites?.waitForLoading()
        XCTAssertEqual(service.userReads.count, 3); XCTAssertNil(detail.error)
    }

    func testSeparateSectionSearchesSurviveSwitchingAndProfileReturn() async throws {
        let service = ProfileLifecycleFixture(), detail = UserProfileModel(lookup: "42"), generation = UUID()
        await detail.load(service: service, generation: generation, section: "about", blacklist: "", pageSize: 2)
        let favorites = try XCTUnwrap(detail.favorites), uploads = try XCTUnwrap(detail.uploads)
        favorites.search("fav:reader rating:s"); await favorites.waitForLoading()
        uploads.search("user:reader order:score"); await uploads.waitForLoading()
        let requests = service.queries
        detail.loadSection("favorites"); detail.loadSection("uploads")
        await detail.load(service: service, generation: generation, section: "favorites", blacklist: "", pageSize: 2)
        XCTAssertTrue(detail.favorites === favorites); XCTAssertTrue(detail.uploads === uploads)
        XCTAssertEqual(favorites.query, "fav:reader rating:s")
        XCTAssertEqual(uploads.query, "user:reader order:score")
        XCTAssertEqual(service.queries, requests)
    }

    func testNewAccountGenerationCannotReceiveLatePreviousProfileOrPosts() async throws {
        let previous = ProfileLifecycleFixture(name: "previous"), current = ProfileLifecycleFixture(name: "current")
        let detail = UserProfileModel(lookup: "42"), currentGeneration = UUID()
        previous.holdNextUser = true
        let oldLoad = Task { await detail.load(service: previous, generation: UUID(), section: "uploads", blacklist: "", pageSize: 2) }
        await previous.waitUntilHeld()
        detail.invalidate()
        await detail.load(service: current, generation: currentGeneration, section: "uploads", blacklist: "", pageSize: 2)
        let uploads = try XCTUnwrap(detail.uploads); await uploads.waitForLoading()
        previous.release(); _ = await oldLoad.value
        XCTAssertEqual(detail.generation, currentGeneration); XCTAssertEqual(detail.user?.name, "current")
        XCTAssertTrue(detail.uploads === uploads); XCTAssertEqual(uploads.query, "user:current")
        XCTAssertTrue(previous.queries.isEmpty); XCTAssertNil(detail.error)
    }
}

@MainActor private final class ProfileLifecycleFixture: UserProfileServing {
    let value: NativeUser
    var userReads: [String] = []
    var queries: [String] = []
    var failNextUser = false
    var holdNextUser = false
    private var held: CheckedContinuation<NativeUser, Never>?
    private var waiting: CheckedContinuation<Void, Never>?
    init(name: String = "reader") {
        value = NativeUser(id: 42, name: name, avatarID: nil, hasCroppedAvatar: false, about: nil, artInfo: nil,
                           createdAt: "", level: "Member", favoriteCount: 4, editCount: 0, uploadCount: 4,
                           forumCount: 0, commentCount: 0)
    }
    func user(lookup: String) async throws -> NativeUser {
        userReads.append(lookup)
        if failNextUser { failNextUser = false; throw NativeAPIError.transport }
        if holdNextUser {
            holdNextUser = false
            return await withCheckedContinuation { continuation in
                held = continuation; waiting?.resume(); waiting = nil
            }
        }
        return value
    }
    func waitUntilHeld() async {
        if held != nil { return }
        await withCheckedContinuation { waiting = $0 }
    }
    func release() { held?.resume(returning: value); held = nil }
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
        let tags = query["tags"] ?? ""; queries.append(tags)
        let base: Int64 = tags.hasPrefix("fav:") ? 100 : 200
        let ids = Array((1...4).map { base + Int64($0) }.dropFirst((page - 1) * limit).prefix(limit))
        let posts = ids.map { Post(id: $0, previewURL: nil, fileURL: nil, mediaVariants: []) }
        return PostPage(posts: posts, page: page, rawCount: posts.count)
    }
    func post(id: Int64) async throws -> Post { Post(id: id, previewURL: nil, fileURL: nil, mediaVariants: []) }
}
