import XCTest
@testable import E1547

@MainActor final class NativeTaskDownloadTests: XCTestCase {
    func testExplicitDownloadsHonorPageExceptionsAndConfirmedFavoritesWithoutChangingBlacklist() async throws {
        let bundled = try XCTUnwrap(Bundle.main.url(forResource: "sample.mp4", withExtension: nil, subdirectory: "media"))
        let expected = try Data(contentsOf: bundled)
        for allowance in ["rule", "post", "favorite"] {
            let fixture = try DownloadTaskFixture()
            try fixture.store.saveBlacklist("cat\ndog", for: fixture.owner.id)
            var post = Post(id: 501, previewURL: nil, fileURL: URL(string: "http://127.0.0.1:18087/protected/media/sample.mp4"), mediaVariants: [])
            post.fileExtension = "mp4"; post.tags = ["general": ["cat"]]
            post.favorited = allowance == "favorite"; post.favoriteStateKnown = true
            let remote = DownloadTaskRemote(post: post), photos = DownloadTaskPhotos()
            let page = PostsModel(service: remote, sessionID: UUID(), query: "", blacklist: "cat\ndog", limit: 75, favoriteBypass: allowance == "favorite")
            if allowance == "rule" { page.allowedRules = ["cat"] }
            if allowance == "post" { page.allowedPosts = [post.id] }
            XCTAssertFalse(page.isBlocked(post), "The initiating page permits this explicit action: \(allowance)")
            let queue = NativeTaskQueue(store: fixture.store, photos: photos, files: fixture.files, makeRemote: { _, _ in remote })
            queue.activate(identity: fixture.owner, generation: UUID())

            let ids = try await queue.enqueue(posts: [post], action: .download, identity: fixture.owner)
            await queue.waitForIdle()

            let completed = try XCTUnwrap(queue.repository.current(id: ids[0], identityID: fixture.owner.id))
            XCTAssertEqual(completed.status, .completed, allowance)
            XCTAssertNil(completed.error, allowance)
            XCTAssertEqual(photos.savedBytes, [expected], "PhotoKit receives the original bytes: \(allowance)")
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(queue.localOriginal(completed))), expected)
            XCTAssertEqual(try fixture.store.preferences(for: fixture.owner.id).blacklist, "cat\ndog")

            let relaunched = NativeTaskQueue(store: fixture.store, photos: photos, files: fixture.files, makeRemote: { _, _ in remote })
            relaunched.activate(identity: fixture.owner, generation: UUID()); await relaunched.waitForIdle()
            XCTAssertEqual(try relaunched.repository.current(id: ids[0], identityID: fixture.owner.id)?.status, .completed)
            XCTAssertEqual(photos.savedBytes.count, 1, "A completed explicit save is not replayed on queue recreation")
        }
    }

    func testProtectedOriginalDownloadMatchesEveryByteAndRedirectStripsScopedHeaders() async throws {
        let fixture = try DownloadTaskFixture()
        let bundled = try XCTUnwrap(Bundle.main.url(forResource: "sample.mp4", withExtension: nil, subdirectory: "media"))
        let expected = try Data(contentsOf: bundled)
        let context = MediaRequestContext(identity: fixture.owner, secrets: fixture.secrets)
        for route in ["sample.mp4", "redirect.mp4"] {
            let (post, task) = try fixture.task(route: route)
            let file = try await QueuedOriginalDownloader(files: fixture.files).download(post: post, task: task, context: context) { _ in }
            XCTAssertEqual(try Data(contentsOf: file), expected)
        }
        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:18087/__observations")!)
        let values = try JSONDecoder().decode([DownloadObservation].self, from: data)
        let first = try XCTUnwrap(values.last { $0.path == "/protected/media/redirect.mp4" })
        XCTAssertTrue(first.hasAuthorization); XCTAssertTrue(first.hasCookie); XCTAssertTrue(first.hasPrivateHeader)
        let redirected = try XCTUnwrap(values.last { $0.path == "/media/sample.mp4" && $0.host == "localhost:18087" })
        XCTAssertFalse(redirected.hasAuthorization); XCTAssertFalse(redirected.hasCookie); XCTAssertFalse(redirected.hasPrivateHeader)
    }
    func testCancellationStopsRealSlowTransferAndRemovesPartialArtifact() async throws {
        let fixture = try DownloadTaskFixture()
        let (post, task) = try fixture.task(route: "slow.mp4")
        let context = MediaRequestContext(identity: fixture.owner, secrets: fixture.secrets)
        let operation = Task { try await QueuedOriginalDownloader(files: fixture.files).download(post: post, task: task, context: context) { _ in } }
        try await Task.sleep(for: .milliseconds(30)); operation.cancel()
        do { _ = try await operation.value; XCTFail("Cancelled transfer must not return an original") } catch is CancellationError { }
        let destination = try fixture.files.destination(task: task)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }
    func testUnauthorizedAndLocalMediaSourcesNeverProduceACompletedFile() async throws {
        let fixture = try DownloadTaskFixture()
        let (post, task) = try fixture.task(route: "sample.mp4")
        let invalid = MediaRequestContext(identity: fixture.owner, secrets: IdentitySecrets(apiKey: "wrong-key"))
        do {
            _ = try await QueuedOriginalDownloader(files: fixture.files).download(post: post, task: task, context: invalid) { _ in }
            XCTFail("Expected authentication failure")
        } catch { XCTAssertEqual(error as? NativeTaskError, .authentication) }
        let local = Post(id: 99, previewURL: nil, fileURL: URL(fileURLWithPath: "/private/task-source"), mediaVariants: [])
        do {
            _ = try await QueuedOriginalDownloader(files: fixture.files).download(post: local, task: task, context: invalid) { _ in }
            XCTFail("Server media cannot enter a local file loader")
        } catch { XCTAssertEqual(error as? NativeTaskError, .missingFile) }
    }
}

@MainActor private final class DownloadTaskFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("task-download-" + UUID().uuidString)
    let suite = "task.download.\(UUID())"
    let files: TaskFileStorage
    let store: IdentityStore
    let owner: Identity
    let secrets = IdentitySecrets(apiKey: "test-key", headers: ["Cookie": "session=fixture", "X-Private-Key": "fixture"])
    init() throws {
        files = TaskFileStorage(root: root)
        store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: DownloadTaskVault(), defaults: UserDefaults(suiteName: suite)!, taskFiles: files)
        owner = try store.save(id: nil, host: "http://127.0.0.1:18087", username: "reader", secrets: secrets)
    }
    func task(route: String) throws -> (Post, NativeQueuedTask) {
        var post = Post(id: Int64.random(in: 1...100_000), previewURL: nil, fileURL: URL(string: "http://127.0.0.1:18087/protected/media/" + route), mediaVariants: [])
        post.fileExtension = "mp4"
        let repository = NativeTaskRepository(store: store)
        _ = try repository.enqueue(posts: [post], action: .download, identity: owner, upvote: false)
        return (post, try XCTUnwrap(repository.claim(identity: owner, downloads: true)))
    }
    deinit { try? FileManager.default.removeItem(at: root); UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
}
@MainActor private final class DownloadTaskVault: SecretStorage {
    var values: [UUID: IdentitySecrets] = [:]
    func read(_ id: UUID) throws -> IdentitySecrets? { values[id] }
    func write(_ value: IdentitySecrets, for id: UUID) throws { values[id] = value }
    func remove(_ id: UUID) throws { values[id] = nil }
}
private struct DownloadObservation: Decodable {
    let path: String
    let host: String
    let hasAuthorization: Bool
    let hasCookie: Bool
    let hasPrivateHeader: Bool
}

@MainActor private final class DownloadTaskRemote: NativeTaskRemote, PostServing {
    let value: Post
    init(post: Post) { value = post }
    func post(id: Int64) async throws -> Post { value }
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
        PostPage(posts: page == 1 ? [value] : [], page: page, rawCount: page == 1 ? 1 : 0)
    }
    func setFavorite(id: Int64, favorite: Bool) async throws { XCTFail("A download must not mutate favorites") }
    func vote(id: Int64, score: Int, noUnvote: Bool) async throws { XCTFail("A download must not vote") }
    func close() {}
}

@MainActor private final class DownloadTaskPhotos: PhotoLibraryWriting {
    var authorized = true
    var savedBytes: [Data] = []
    func requestAuthorization() async -> Bool { authorized }
    func save(file: URL, filename: String, fileExtension: String) async throws {
        savedBytes.append(try Data(contentsOf: file))
    }
}
