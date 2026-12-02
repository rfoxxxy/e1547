import XCTest
import SwiftData
import UserNotifications
@testable import E1547

@MainActor final class FollowOutboxTests: XCTestCase {
    func testWildcardAndUppercaseSinglesMatchFullORBatch() async throws {
        let context = try OutboxContext(), remote = OutboxRemote()
        for expression in ["cat*", "Cat", "Dog"] { try context.store.setSavedExpression(expression, kind: .notify, for: context.identity.id) }
        let posts = (1...15).map { id in post(Int64(id), tag: id <= 5 ? "catfish" : id <= 10 ? "cat" : "dog") }
        remote.responses = [.success(PostPage(posts: posts, page: 1, rawCount: 15))]
        let events = try await FollowSyncEngine(identity: context.identity, repository: context.follows, remote: remote, minimumStep: .zero).run()
        XCTAssertEqual(events.count, 3)
        let values = try context.follows.all(for: context.identity.id)
        XCTAssertEqual(values.first { $0.expression == "cat*" }?.latestPostID, 10)
        XCTAssertEqual(values.first { $0.expression == "Cat" }?.latestPostID, 10)
        XCTAssertEqual(values.first { $0.expression == "Dog" }?.latestPostID, 15)
        XCTAssertTrue(remote.aliasesRequested.isEmpty)
    }

    func testEarlierCommittedDeltaSurvivesLaterRequestFailureAndRecreation() async throws {
        let context = try OutboxContext(), remote = OutboxRemote()
        let original = try context.baseline()
        try context.store.setSavedExpression("dog score:>10", kind: .notify, for: context.identity.id)
        remote.responses = [.success(PostPage(posts: [post(101)], page: 1, rawCount: 1)), .failure(.transport)]
        do {
            _ = try await FollowSyncEngine(identity: context.identity, repository: context.follows, remote: remote, minimumStep: .zero).run(force: true, queueNotifications: true)
            XCTFail("Second request must fail")
        } catch { XCTAssertEqual(error as? NativeAPIError, .transport) }
        XCTAssertEqual(try context.follows.current(id: original.id, identityID: context.identity.id)?.latestPostID, 101)
        let restored = try IdentityStore(container: context.store.persistence, vault: context.vault, defaults: context.defaults)
        XCTAssertEqual(try FollowNotificationOutbox(store: restored).pending(identityID: context.identity.id).count, 1)
        let backend = OutboxBackend(), notifications = FollowNotifications(backend: backend)
        try await drain(notifications, context: context)
        XCTAssertEqual(backend.added.count, 1); XCTAssertEqual(backend.added.first?.payload.postID, 101)
        XCTAssertTrue(try context.outbox.pending(identityID: context.identity.id).isEmpty)
        try await drain(notifications, context: context)
        XCTAssertEqual(backend.added.count, 1)
    }

    func testUnsentDeltasCoalesceAndOSReceiptAcknowledgesAttemptWithoutRepeatingAlert() async throws {
        let context = try OutboxContext()
        let original = try context.baseline()
        try context.advance(original, post: post(101))
        let firstID = try XCTUnwrap(context.outbox.pending(identityID: context.identity.id).first?.id)
        try context.advance(original, post: post(102))
        let combined = try XCTUnwrap(context.outbox.pending(identityID: context.identity.id).first)
        XCTAssertEqual(combined.id, firstID); XCTAssertEqual(combined.delta, 2); XCTAssertEqual(combined.latestPostID, 102)
        try context.outbox.markAttempted(combined)
        try context.advance(original, post: post(103))
        XCTAssertEqual(try context.outbox.pending(identityID: context.identity.id).count, 2)
        let backend = OutboxBackend(); backend.storedReceipts[combined.payload.identifier] = combined.id.uuidString
        let notifications = FollowNotifications(backend: backend)
        try await drain(notifications, context: context)
        XCTAssertEqual(backend.added.count, 1); XCTAssertEqual(backend.added.first?.payload.postID, 103)
        XCTAssertFalse(try XCTUnwrap(backend.added.first).quiet)
        XCTAssertTrue(try context.outbox.pending(identityID: context.identity.id).isEmpty)
    }

    func testCancellationAfterOSSubmissionKeepsDurableDeltaAndRetriesQuietly() async throws {
        let context = try OutboxContext(), backend = OutboxBackend()
        let original = try context.baseline(); try context.advance(original, post: post(101))
        let notifications = FollowNotifications(backend: backend)
        backend.cancelAfterAdd = true
        let task = Task { try await self.drain(notifications, context: context) }
        do { try await task.value; XCTFail("Expected cancellation") } catch is CancellationError { }
        let pending = try XCTUnwrap(context.outbox.pending(identityID: context.identity.id).first)
        XCTAssertTrue(pending.attempted); XCTAssertTrue(backend.storedReceipts.isEmpty)
        backend.cancelAfterAdd = false
        try await drain(notifications, context: context)
        XCTAssertEqual(backend.added.count, 2)
        XCTAssertEqual(backend.added.filter { !$0.quiet }.count, 1, "An unknown prior submission cannot produce a second banner")
        XCTAssertTrue(try context.outbox.pending(identityID: context.identity.id).isEmpty)
    }

    func testDeniedPermissionAndReadClearOnlyTheirIdentityOutbox() async throws {
        let context = try OutboxContext(), backend = OutboxBackend()
        let original = try context.baseline(); try context.advance(original, post: post(101))
        let other = try context.store.save(id: nil, host: "https://example.test", username: nil, secrets: IdentitySecrets())
        try context.store.setSavedExpression("dog", kind: .notify, for: other.id)
        let otherFollow = try XCTUnwrap(context.follows.all(for: other.id).first)
        _ = try context.follows.apply(snapshot: otherFollow, posts: [post(100)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now, queueNotification: true)
        _ = try context.follows.apply(snapshot: otherFollow, posts: [post(101)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now, queueNotification: true)
        backend.status = UNAuthorizationStatus.denied.rawValue
        let notifications = FollowNotifications(backend: backend)
        try await drain(notifications, context: context)
        XCTAssertTrue(backend.added.isEmpty); XCTAssertTrue(try context.outbox.pending(identityID: context.identity.id).isEmpty)
        XCTAssertEqual(try context.outbox.pending(identityID: other.id).count, 1)
        backend.status = UNAuthorizationStatus.authorized.rawValue
        try await drain(notifications, context: context)
        XCTAssertTrue(backend.added.isEmpty)
        try context.follows.markRead(ids: [otherFollow.id], identityID: other.id)
        XCTAssertTrue(try context.outbox.pending(identityID: other.id).isEmpty)
        try context.advance(original, post: post(102))
        try context.follows.setKind(.bookmark, ids: [original.id], identityID: context.identity.id)
        XCTAssertTrue(try context.outbox.pending(identityID: context.identity.id).isEmpty)
    }

    func testV5MigrationPreservesExistingUnseenAsBaselineWithoutInventingAlerts() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("v5.store"), identityID = UUID()
        try createV5(url: url, identityID: identityID)
        let schema = Schema(versionedSchema: NativeSchemaV8.self)
        let container = try ModelContainer(for: schema, migrationPlan: NativeMigrationPlan.self, configurations: ModelConfiguration(schema: schema, url: url))
        let context = ModelContext(container)
        XCTAssertEqual(try context.fetch(FetchDescriptor<SavedExpressionRecord>()).first?.unseenCount, 3)
        XCTAssertEqual(try context.fetch(FetchDescriptor<FollowThumbnailRecord>()).first?.postID, 100)
        XCTAssertTrue(try context.fetch(FetchDescriptor<FollowNotificationOutboxRecord>()).isEmpty)
    }
    private func createV5(url: URL, identityID: UUID) throws {
        let schema = Schema(versionedSchema: NativeSchemaV5.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        let context = ModelContext(container)
        context.insert(IdentityRecord(id: identityID, host: "https://e926.net", username: nil))
        let follow = SavedExpressionRecord(identityID: identityID, expression: "cat", kind: .notify)
        follow.latestPostID = 100; follow.unseenCount = 3; follow.thumbnail = "https://example.test/100.jpg"; context.insert(follow)
        context.insert(FollowThumbnailRecord(followID: follow.id, identityID: identityID, postID: 100, url: "https://example.test/100.jpg"))
        try context.save()
    }
    private func post(_ id: Int64, tag: String = "cat") -> Post {
        var post = Post(id: id, previewURL: nil, fileURL: nil, mediaVariants: []); post.tags = ["general": [tag]]; return post
    }
    private func drain(_ notifications: FollowNotifications, context: OutboxContext) async throws {
        try await notifications.drain(identity: context.identity, networkRevision: context.store.networkRevision(for: context.identity.id), store: context.store,
            context: MediaRequestContext(identity: context.identity, secrets: IdentitySecrets()))
    }
}

@MainActor private final class OutboxContext {
    let suite = "follow.outbox.\(UUID())"
    let defaults: UserDefaults
    let vault = OutboxVault()
    let store: IdentityStore
    let identity: Identity
    let follows: FollowRepository
    let outbox: FollowNotificationOutbox
    init() throws {
        defaults = UserDefaults(suiteName: suite)!
        store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: vault, defaults: defaults)
        identity = store.active!; follows = FollowRepository(store: store); outbox = FollowNotificationOutbox(store: store)
    }
    deinit { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    func baseline() throws -> SavedExpression {
        try store.setSavedExpression("cat", kind: .notify, for: identity.id)
        let value = try XCTUnwrap(follows.all(for: identity.id).first)
        var post = Post(id: 100, previewURL: nil, fileURL: nil, mediaVariants: []); post.tags = ["general": ["cat"]]
        return try XCTUnwrap(follows.apply(snapshot: value, posts: [post], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now, queueNotification: true)).after
    }
    func advance(_ snapshot: SavedExpression, post: Post) throws {
        _ = try follows.apply(snapshot: snapshot, posts: [post], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now, queueNotification: true)
    }
}
@MainActor private final class OutboxVault: SecretStorage {
    var values: [UUID: IdentitySecrets] = [:]
    func read(_ id: UUID) throws -> IdentitySecrets? { values[id] }
    func write(_ value: IdentitySecrets, for id: UUID) throws { values[id] = value }
    func remove(_ id: UUID) throws { values[id] = nil }
}
@MainActor private final class OutboxRemote: FollowRemote {
    var responses: [Result<PostPage, NativeAPIError>] = []
    var aliasesRequested: [String] = []
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage { try responses.removeFirst().get() }
    func aliases(tag: String) async throws -> [NativeTagAlias] { aliasesRequested.append(tag); return [] }
    func pool(id: Int64) async throws -> NativePool { throw NativeAPIError.http(status: 404) }
}
@MainActor private final class OutboxBackend: FollowNotificationBackend {
    var status = UNAuthorizationStatus.authorized.rawValue
    var storedReceipts: [String: String] = [:]
    var added: [FollowNotificationDelivery] = []
    var cancelAfterAdd = false
    func requestPermission() async {}
    func authorization() async -> Int { status }
    func identifiers() async -> [String] { Array(storedReceipts.keys) }
    func receipts() async -> [String: String] { storedReceipts }
    func remove(_ identifiers: [String]) { for id in identifiers { storedReceipts[id] = nil } }
    func add(_ delivery: FollowNotificationDelivery) async throws {
        added.append(delivery)
        if let id = delivery.eventID { storedReceipts[delivery.payload.identifier] = id.uuidString }
        if cancelAfterAdd { withUnsafeCurrentTask { $0?.cancel() } }
    }
}
