import XCTest
import AVFoundation
import Kingfisher
@testable import E1547

@MainActor final class PostsModelTests: XCTestCase {
    func testHiddenAndShortPagesContinueUntilRawEmptyAndDoNotLosePosts() async {
        let service = PageFixture()
        var blocked = post(1); blocked.tags = ["general": ["cat"]]
        service.pages = [1: [blocked], 2: [post(2)], 3: []]
        let model = PostsModel(service: service, sessionID: UUID(), query: "", blacklist: "cat", limit: 75)
        model.loadMore(); await model.waitForLoading()
        XCTAssertEqual(service.requestedPages, [1, 2])
        XCTAssertEqual(model.visiblePosts.map(\.id), [2])
        XCTAssertEqual(model.posts.map(\.id), [1, 2])
        XCTAssertTrue(model.hasMore)
        model.loadMore(); await model.waitForLoading()
        XCTAssertEqual(service.requestedPages, [1, 2, 3])
        XCTAssertFalse(model.hasMore)
        model.showBlocked = true
        XCTAssertEqual(model.visiblePosts.map(\.id), [1, 2])
        XCTAssertTrue(model.isBlocked(blocked))
        model.allowedPosts.insert(1)
        XCTAssertFalse(model.isBlocked(blocked))
    }

    func testFavoriteBypassRequiresConfirmedStateWithoutChangingDisplayFallback() {
        let model = PostsModel(service: PageFixture(), sessionID: UUID(), query: "", blacklist: "cat", limit: 75, favoriteBypass: true)
        var value = post(1); value.tags = ["general": ["cat"]]; value.favorited = true
        value.favoriteStateKnown = false
        XCTAssertTrue(value.favorited, "The display fallback remains separate from policy proof")
        XCTAssertTrue(model.isBlocked(value))
        value.favoriteStateKnown = true
        XCTAssertFalse(model.isBlocked(value))
        value.favorited = false
        XCTAssertTrue(model.isBlocked(value))
    }

    func testFailureRetriesSamePageAndNewSearchRejectsUncooperativeOldResponse() async throws {
        let service = PageFixture()
        service.pages = [1: [post(1)], 2: [post(2)]]
        service.failNext = true
        let model = PostsModel(service: service, sessionID: UUID(), query: "", blacklist: "", limit: 75)
        model.loadMore(); await model.waitForLoading()
        XCTAssertEqual(model.nextPage, 1)
        XCTAssertNotNil(model.error)
        model.loadMore(); await model.waitForLoading()
        XCTAssertEqual(service.requestedPages, [1, 1])
        XCTAssertEqual(model.posts.map(\.id), [1])
        service.delayedQuery = "old"
        model.search("old")
        try await Task.sleep(for: .milliseconds(20))
        model.search("new"); await model.waitForLoading()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(model.query, "new")
        XCTAssertEqual(model.posts.map(\.id), [1])
    }

    func testRefreshPreservesPageExceptionsAndBlockedVisibility() async {
        let service = PageFixture()
        var ruleAllowed = post(1); ruleAllowed.tags = ["general": ["cat"]]
        var postAllowed = post(2); postAllowed.tags = ["general": ["dog"]]
        var hidden = post(3); hidden.tags = ["general": ["bird"]]
        service.pages = [1: [ruleAllowed, postAllowed, hidden, post(4)]]
        let model = PostsModel(service: service, sessionID: UUID(), query: "animals", blacklist: "cat\ndog\nbird", limit: 75)
        model.loadMore(); await model.waitForLoading()
        model.allowedRules = ["cat"]; model.allowedPosts = [2]; model.showBlocked = true

        await model.refresh()

        XCTAssertEqual(service.requestedPages, [1, 1])
        XCTAssertEqual(model.allowedRules, ["cat"]); XCTAssertEqual(model.allowedPosts, [2])
        XCTAssertTrue(model.showBlocked)
        XCTAssertEqual(model.visiblePosts.map(\.id), [1, 2, 3, 4])
        model.showBlocked = false
        XCTAssertEqual(model.visiblePosts.map(\.id), [1, 2, 4])
        XCTAssertTrue(model.isBlocked(hidden))
    }

    func testQueryChangeClosesGalleryAndPreservesPageFilter() async {
        let service = PageFixture()
        var value = post(1); value.tags = ["general": ["cat"]]
        service.pages = [1: [value]]
        let model = PostsModel(service: service, sessionID: UUID(), query: "", blacklist: "cat", limit: 75)
        model.loadMore(); await model.waitForLoading()
        model.selectedID = 1; model.allowedPosts = [1]; model.allowedRules = ["cat"]
        model.blacklistEnabled = false; model.showBlocked = true
        model.search("dog"); await model.waitForLoading()
        XCTAssertNil(model.selectedID)
        XCTAssertEqual(model.allowedPosts, [1]); XCTAssertEqual(model.allowedRules, ["cat"])
        XCTAssertFalse(model.blacklistEnabled); XCTAssertTrue(model.showBlocked)
        XCTAssertEqual(model.visiblePosts.map(\.id), [1])
    }

    func testNewPageAndAccountModelsDoNotInheritTemporaryExceptions() async {
        let service = PageFixture()
        var value = post(1); value.tags = ["general": ["cat"]]
        service.pages = [1: [value, post(2)]]
        let sessionID = UUID()
        let original = PostsModel(service: service, sessionID: sessionID, query: "", blacklist: "cat", limit: 75)
        original.allowedPosts = [1]; original.allowedRules = ["cat"]
        original.blacklistEnabled = false; original.showBlocked = true

        for generation in [sessionID, UUID()] {
            let fresh = PostsModel(service: service, sessionID: generation, query: "", blacklist: "cat", limit: 75)
            fresh.loadMore(); await fresh.waitForLoading()
            XCTAssertTrue(fresh.allowedPosts.isEmpty); XCTAssertTrue(fresh.allowedRules.isEmpty)
            XCTAssertTrue(fresh.blacklistEnabled); XCTAssertFalse(fresh.showBlocked)
            XCTAssertEqual(fresh.visiblePosts.map(\.id), [2])
        }
    }

    func testBlacklistUpdatePreservesPageExceptionsAndAdoptsNewRules() async {
        let service = PageFixture()
        var ruleAllowed = post(1); ruleAllowed.tags = ["general": ["cat"]]
        var postAllowed = post(2); postAllowed.tags = ["general": ["dog"]]
        var newlyBlocked = post(3); newlyBlocked.tags = ["general": ["bird"]]
        service.pages = [1: [ruleAllowed, postAllowed, newlyBlocked]]
        let model = PostsModel(service: service, sessionID: UUID(), query: "", blacklist: "cat\ndog", limit: 75)
        model.loadMore(); await model.waitForLoading()
        model.allowedRules = ["cat"]; model.allowedPosts = [2]; model.selectedID = 3

        model.updateBlacklist("cat\ndog\nbird")

        XCTAssertEqual(model.allowedRules, ["cat"]); XCTAssertEqual(model.allowedPosts, [2])
        XCTAssertEqual(model.visiblePosts.map(\.id), [1, 2])
        XCTAssertTrue(model.isBlocked(newlyBlocked)); XCTAssertNil(model.selectedID)
        model.blacklistEnabled = false
        model.updateBlacklist("cat\ndog\nbird\nfish")
        XCTAssertFalse(model.blacklistEnabled)
        XCTAssertEqual(model.visiblePosts.map(\.id), [1, 2, 3])
    }

    func testPageSizePreferenceAppliesOnReloadWithoutChangingExistingPageBoundaries() async {
        let service = PageFixture(); service.pages = [1: [post(1)], 2: [post(2)]]
        let model = PostsModel(service: service, sessionID: UUID(), query: "cat", blacklist: "", limit: 2)
        model.loadMore(); await model.waitForLoading(); model.selectedID = 1
        model.setPageSize(3)
        XCTAssertEqual(model.limit, 2)
        XCTAssertEqual(model.selectedID, 1)
        model.loadMore(); await model.waitForLoading()
        XCTAssertEqual(service.requestedLimits, [2, 2])
        XCTAssertEqual(model.posts.map(\.id), [1, 2])
        await model.refresh()
        XCTAssertEqual(service.requestedLimits, [2, 2, 3])
        XCTAssertEqual(service.requestedPages, [1, 2, 1])
        XCTAssertEqual(model.query, "cat")
        XCTAssertEqual(model.limit, 3)
    }

    func testRecoveredSessionPreservesLoadedPagesSelectionAndTemporaryExceptions() async throws {
        let original = PageFixture(); original.pages = [1: [post(1), post(4)], 2: [post(2)]]
        let model = PostsModel(service: original, sessionID: UUID(), query: "", blacklist: "cat", limit: 75)
        model.loadMore(); await model.waitForLoading()
        model.selectedID = 1; model.allowedPosts = [1]; model.allowedRules = ["cat"]
        original.delayedQuery = ""
        model.loadMore()
        await Task.yield()
        let recovered = PageFixture(); recovered.pages = [2: [post(3)]]
        recovered.state = PostMutationStore()
        var accepted = post(1); accepted.favorited = true
        recovered.state?.ingest([accepted])
        let generation = UUID()
        model.reconnect(service: recovered, sessionID: generation, blacklist: "cat")
        model.loadMore(); await model.waitForLoading()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(model.sessionID, generation)
        XCTAssertEqual(model.posts.map(\.id), [1, 4, 3])
        XCTAssertEqual(recovered.state?.posts[1]?.favorited, true, "Do not replace accepted state with a stale loaded snapshot")
        XCTAssertNotNil(recovered.state?.posts[4], "Previously loaded posts must remain actionable after recovery")
        XCTAssertEqual(recovered.requestedPages, [2])
        XCTAssertEqual(model.selectedID, 1)
        XCTAssertEqual(model.allowedPosts, [1]); XCTAssertEqual(model.allowedRules, ["cat"])
        XCTAssertEqual(model.limit, 75)
    }

    func testPlayerHandoffQualitySeekAndStopUseOneActivePlayer() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "sample.mp4", withExtension: nil, subdirectory: "media"))
        var value = Post(id: 1, previewURL: nil, fileURL: url, mediaVariants: [])
        value.fileExtension = "mp4"
        let playback = MediaPlaybackSession()
        await playback.load(post: value)
        XCTAssertEqual(playback.state, .ready)
        let originalItem = playback.player.currentItem
        await playback.load(post: value)
        XCTAssertTrue(originalItem === playback.player.currentItem, "Fullscreen handoff keeps the same native item")
        playback.pause()
        await playback.player.seek(to: CMTime(seconds: 0.5, preferredTimescale: 600))
        let variant = NativeMediaVariant(url: url, container: "mp4", codec: "h264", width: 320, height: 240, fps: 24, role: "alternate")
        await playback.load(post: value, preferred: variant)
        XCTAssertEqual(playback.player.currentTime().seconds, 0.5, accuracy: 0.2)
        XCTAssertEqual(playback.player.rate, 0)
        playback.stop()
        XCTAssertNil(playback.player.currentItem); XCTAssertNil(playback.postID)
        XCTAssertEqual(MediaPlaybackSession.seekTarget(current: 2, delta: -10, duration: 30), 0)
        XCTAssertEqual(MediaPlaybackSession.seekTarget(current: 25, delta: 10, duration: 30), 30)
    }

    func testCacheClearMeasuresOnlyImagesAndCanRefill() async throws {
        let identity = Identity(id: UUID(), host: "https://e926.net", username: nil)
        let service = MediaCacheService(identity: identity, secrets: IdentitySecrets())
        let image = try XCTUnwrap(UIImage(data: Data(contentsOf: XCTUnwrap(ProbeMedia.png.url))))
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            service.cache.store(image, forKey: "fixture") { result in
                switch result.diskCacheResult { case .success: continuation.resume(); case .failure(let error): continuation.resume(throwing: error) }
            }
        }
        await service.measure()
        XCTAssertGreaterThan(service.diskBytes, 0); XCTAssertGreaterThan(service.memoryBytes, 0)
        await service.clear()
        XCTAssertEqual(service.diskBytes, 0); XCTAssertEqual(service.memoryBytes, 0)
        try await service.cache.store(image, forKey: "refilled", toDisk: false)
        await service.measure()
        XCTAssertGreaterThan(service.memoryBytes, 0)
        await service.clear()
    }

    func testAppCacheInventoryClearsRemovedIdentitiesAndPreservesDurableFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("com.onevcat.Kingfisher.ImageCache.identity." + UUID().uuidString)
        let removed = root.appendingPathComponent("com.onevcat.Kingfisher.ImageCache.identity." + UUID().uuidString)
        let downloads = root.appendingPathComponent("downloads")
        for directory in [first, removed, downloads] { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        for directory in [first, removed, downloads] { try Data(repeating: 7, count: 512).write(to: directory.appendingPathComponent("original")) }
        let inventory = AppImageCache(root: root)
        await inventory.measure()
        XCTAssertEqual(inventory.diskBytes, 1024)
        await inventory.clear()
        XCTAssertFalse(inventory.failed)
        XCTAssertEqual(inventory.diskBytes, 0)
        XCTAssertEqual(try Data(contentsOf: downloads.appendingPathComponent("original")).count, 512)
    }

    func testSameIdentityCredentialChangesSeparateCacheKeysWithoutCreatingNewDirectories() {
        let identity = Identity(id: UUID(), host: "https://e926.net", username: "reader")
        let first = MediaCacheService(identity: identity, secrets: IdentitySecrets(apiKey: "first"))
        let refresh = MediaCacheService(identity: identity, secrets: IdentitySecrets(apiKey: "first"))
        let changed = MediaCacheService(identity: identity, secrets: IdentitySecrets(apiKey: "second"))
        XCTAssertEqual(first.cache.diskStorage.directoryURL, changed.cache.diskStorage.directoryURL)
        XCTAssertEqual(first.scope, refresh.scope)
        XCTAssertNotEqual(first.scope, changed.scope)
        let url = URL(string: "https://e926.net/media.jpg")!
        XCTAssertNotEqual(first.resource(url).cacheKey, changed.resource(url).cacheKey)
    }

    private func post(_ id: Int64) -> Post { Post(id: id, previewURL: nil, fileURL: nil, mediaVariants: []) }
}

@MainActor private final class PageFixture: PostServing {
    var state: PostMutationStore?
    var postState: PostMutationStore? { state }
    var pages: [Int: [Post]] = [:]
    var requestedPages: [Int] = []
    var requestedLimits: [Int] = []
    var failNext = false
    var delayedQuery: String?
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
        requestedPages.append(page)
        requestedLimits.append(limit)
        if failNext { failNext = false; throw NativeAPIError.transport }
        if query["tags"] == delayedQuery, delayedQuery != nil {
            // A fixture deliberately ignores cancellation to exercise publication guards.
            await withCheckedContinuation { continuation in DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { continuation.resume() } }
            return PostPage(posts: [Post(id: 999, previewURL: nil, fileURL: nil, mediaVariants: [])], page: page, rawCount: 1)
        }
        let values = pages[page] ?? []
        return PostPage(posts: values, page: page, rawCount: values.count)
    }
    func post(id: Int64) async throws -> Post { Post(id: id, previewURL: nil, fileURL: nil, mediaVariants: []) }
}
