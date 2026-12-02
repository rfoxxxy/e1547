import XCTest
import UserNotifications
@testable import E1547

@MainActor final class FollowNotificationTests: XCTestCase {
    func testPayloadRoundTripAndColdInboxRemainIdentityScoped() throws {
        let suite = "notification.tests.\(UUID())", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let identity = UUID(), follow = UUID()
        let payload = FollowNotificationIntent(identityID: identity, followID: follow, expression: "cat dog", postID: 1000)
        XCTAssertEqual(FollowNotificationIntent(userInfo: payload.userInfo), payload)
        XCTAssertNotEqual(payload.identifier, FollowNotificationIntent.identifier(identityID: UUID(), followID: follow))
        let inbox = NotificationInbox(defaults: defaults); inbox.receive(payload)
        XCTAssertEqual(NotificationInbox(defaults: defaults).intent, payload)
        var invalid = payload.userInfo; invalid["version"] = 2
        XCTAssertNil(FollowNotificationIntent(userInfo: invalid))
        inbox.clear(); XCTAssertNil(NotificationInbox(defaults: defaults).intent)
    }

    func testNotificationSelectsPayloadIdentityThenWaitsForReadyAndUnlock() async throws {
        let context = try NotificationContext()
        let original = try XCTUnwrap(context.store.active)
        let target = try context.store.save(id: nil, host: "http://127.0.0.1:18087", username: nil, secrets: IdentitySecrets())
        try context.store.setSavedExpression("cat", kind: .notify, for: target.id)
        let record = try XCTUnwrap(context.store.savedExpressions(for: target.id).first)
        context.inbox.receive(.init(identityID: target.id, followID: record.id, expression: "cat", postID: 1000))
        let session = AccountSession(store: context.store); session.activate(original, refreshImmediately: false)
        defer { session.api?.close() }
        context.navigation.consumeNotification(onboardingComplete: false, store: context.store, session: session, inbox: context.inbox)
        XCTAssertEqual(context.store.activeID, original.id)
        context.navigation.isUnlocked = false
        context.navigation.consumeNotification(onboardingComplete: true, store: context.store, session: session, inbox: context.inbox)
        XCTAssertEqual(context.store.activeID, original.id)
        context.navigation.isUnlocked = true
        context.navigation.consumeNotification(onboardingComplete: true, store: context.store, session: session, inbox: context.inbox)
        XCTAssertEqual(context.store.activeID, target.id); XCTAssertEqual(session.identity, target)
        XCTAssertTrue(context.navigation.followsPath.isEmpty); XCTAssertNotNil(context.inbox.intent)
        let until = ContinuousClock.now + .seconds(5)
        while session.state != .ready, ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(session.state, .ready)
        context.navigation.consumeNotification(onboardingComplete: true, store: context.store, session: session, inbox: context.inbox)
        XCTAssertEqual(context.navigation.tab, .follows)
        XCTAssertEqual(context.navigation.followsPath, [.search("cat"), .post(1000)])
        XCTAssertNil(context.inbox.intent)
    }

    func testDeletedIdentityAndChangedExpressionCannotRouteStalePayload() throws {
        let context = try NotificationContext()
        let first = try XCTUnwrap(context.store.active)
        try context.store.setSavedExpression("cat", kind: .notify, for: first.id)
        let record = try XCTUnwrap(context.store.savedExpressions(for: first.id).first)
        let payload = FollowNotificationIntent(identityID: first.id, followID: record.id, expression: "cat", postID: nil)
        context.inbox.receive(payload)
        try FollowRepository(store: context.store).update(id: record.id, identityID: first.id, expression: "dog", title: nil, kind: .notify)
        let session = AccountSession(store: context.store)
        context.navigation.consumeNotification(onboardingComplete: true, store: context.store, session: session, inbox: context.inbox)
        XCTAssertNil(context.inbox.intent); XCTAssertTrue(context.navigation.followsPath.isEmpty)
        context.inbox.receive(payload); try context.store.remove(first)
        context.navigation.consumeNotification(onboardingComplete: true, store: context.store, session: session, inbox: context.inbox)
        XCTAssertNil(context.inbox.intent); XCTAssertTrue(context.navigation.followsPath.isEmpty)
    }

    func testUnseenPoolDestinationUsesNewestAndReadUsesPoolOrder() {
        func value(unseen: Int) -> SavedExpression {
            SavedExpression(id: UUID(), identityID: UUID(), expression: "pool:42", title: nil, alias: nil, kind: .notify, latestPostID: 1000, unseenCount: unseen, thumbnail: nil, updatedAt: nil)
        }
        XCTAssertEqual(value(unseen: 1).destination, .poolLatest(42))
        XCTAssertEqual(value(unseen: 0).destination, .pool(42))
    }

    func testDeniedNotificationsBaselineAndRepeatedRefreshDoNotAlert() async throws {
        let context = try NotificationContext(), backend = TestNotificationBackend()
        let notifications = FollowNotifications(backend: backend), repository = FollowRepository(store: context.store)
        let identity = try XCTUnwrap(context.store.active)
        try context.store.setSavedExpression("cat", kind: .notify, for: identity.id)
        var record = try XCTUnwrap(repository.all(for: identity.id).first)
        let baseline = try XCTUnwrap(repository.apply(snapshot: record, posts: [post(100)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now))
        try await deliver(baseline, notifications: notifications, context: context, identity: identity)
        XCTAssertTrue(backend.deliveries.isEmpty)
        record = baseline.after
        let next = try XCTUnwrap(repository.apply(snapshot: record, posts: [post(102), post(101), post(100)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now))
        backend.status = UNAuthorizationStatus.denied.rawValue
        try await deliver(next, notifications: notifications, context: context, identity: identity)
        XCTAssertTrue(backend.deliveries.isEmpty); XCTAssertTrue(notifications.denied)
        backend.status = UNAuthorizationStatus.authorized.rawValue
        try await deliver(next, notifications: notifications, context: context, identity: identity)
        XCTAssertEqual(backend.deliveries.count, 1); XCTAssertNil(backend.deliveries.first?.payload.postID)
        let repeated = try XCTUnwrap(repository.apply(snapshot: next.after, posts: [post(102), post(101)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now))
        try await deliver(repeated, notifications: notifications, context: context, identity: identity)
        XCTAssertEqual(backend.deliveries.count, 1)
        let one = try XCTUnwrap(repository.apply(snapshot: repeated.after, posts: [post(103)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now))
        try await deliver(one, notifications: notifications, context: context, identity: identity)
        XCTAssertEqual(backend.deliveries.last?.payload.postID, 103)
        XCTAssertEqual(backend.ids.count, 1, "The same follow replaces its own notification")
        XCTAssertEqual(try repository.current(id: record.id, identityID: identity.id)?.unseenCount, 3)
    }

    func testReadDuringNotificationAddAndCancellationRemoveLateDelivery() async throws {
        let context = try NotificationContext(), backend = TestNotificationBackend()
        let notifications = FollowNotifications(backend: backend), repository = FollowRepository(store: context.store)
        let identity = try XCTUnwrap(context.store.active)
        try context.store.setSavedExpression("cat", kind: .notify, for: identity.id)
        let record = try XCTUnwrap(repository.all(for: identity.id).first)
        let first = try XCTUnwrap(repository.apply(snapshot: record, posts: [post(100)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now))
        let next = try XCTUnwrap(repository.apply(snapshot: first.after, posts: [post(101)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now))
        backend.beforeAdd = { try repository.markRead(ids: [record.id], identityID: identity.id) }
        try await deliver(next, notifications: notifications, context: context, identity: identity)
        XCTAssertEqual(backend.deliveries.count, 1); XCTAssertTrue(backend.ids.isEmpty)
        backend.beforeAdd = nil; backend.cancelDuringAdd = true
        let later = try XCTUnwrap(repository.apply(snapshot: next.after, posts: [post(102)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now))
        let task = Task { try await self.deliver(later, notifications: notifications, context: context, identity: identity) }
        do { try await task.value; XCTFail("Cancellation must propagate") } catch is CancellationError { }
        XCTAssertTrue(backend.ids.isEmpty)
    }

    func testReconciliationUsesCurrentReadStateAndKeepsOtherOwnersNotifications() async throws {
        let context = try NotificationContext(), backend = TestNotificationBackend()
        let notifications = FollowNotifications(backend: backend), repository = FollowRepository(store: context.store)
        let identity = try XCTUnwrap(context.store.active)
        try context.store.setSavedExpression("cat", kind: .notify, for: identity.id)
        let record = try XCTUnwrap(repository.all(for: identity.id).first)
        let first = try XCTUnwrap(repository.apply(snapshot: record, posts: [post(100)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now))
        _ = try repository.apply(snapshot: first.after, posts: [post(101)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now)
        let live = FollowNotificationIntent.identifier(identityID: identity.id, followID: record.id)
        backend.ids = [live, FollowNotificationIntent.identifier(identityID: UUID(), followID: UUID()), "unrelated-feature"]
        backend.beforeIdentifiersReturn = { try? repository.markRead(ids: [record.id], identityID: identity.id) }
        await notifications.reconcile(store: context.store)
        XCTAssertEqual(backend.ids, ["unrelated-feature"])
    }

    func testExpirationBeforeAttachmentCancelsWorkAndCompletesOnlyOnce() async {
        let result = BackgroundResult()
        let lease = FollowBackgroundLease { result.complete($0) }
        lease.expire()
        let task = Task { do { try await Task.sleep(for: .seconds(5)) } catch { }; result.cancelled(Task.isCancelled) }
        lease.attach(task)
        await task.value
        lease.expire(); lease.complete(success: true)
        XCTAssertEqual(result.values, [false]); XCTAssertTrue(result.wasCancelled)
        let success = BackgroundResult(), completed = FollowBackgroundLease { success.complete($0) }
        completed.complete(success: true); completed.expire(); completed.complete(success: false)
        XCTAssertEqual(success.values, [true])
    }
    private func post(_ id: Int64) -> Post { Post(id: id, previewURL: nil, fileURL: nil, mediaVariants: []) }
    private func deliver(_ event: FollowSyncEvent, notifications: FollowNotifications, context: NotificationContext, identity: Identity) async throws {
        try await notifications.deliver(event, identity: identity, networkRevision: context.store.networkRevision(for: identity.id), store: context.store, context: MediaRequestContext(identity: identity, secrets: IdentitySecrets()))
    }
}

@MainActor private final class TestNotificationBackend: FollowNotificationBackend {
    var status = UNAuthorizationStatus.authorized.rawValue
    var ids: Set<String> = []
    var deliveries: [FollowNotificationDelivery] = []
    var beforeAdd: (() throws -> Void)?
    var beforeIdentifiersReturn: (() -> Void)?
    var cancelDuringAdd = false
    func requestPermission() async {}
    func authorization() async -> Int { status }
    func identifiers() async -> [String] { beforeIdentifiersReturn?(); return Array(ids) }
    func remove(_ identifiers: [String]) { ids.subtract(identifiers) }
    func add(_ delivery: FollowNotificationDelivery) async throws {
        try beforeAdd?()
        deliveries.append(delivery); ids.insert(delivery.payload.identifier)
        if cancelDuringAdd { withUnsafeCurrentTask { $0?.cancel() } }
    }
}
private final class BackgroundResult: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [Bool] = []
    private var cancellation = false
    var values: [Bool] { lock.withLock { results } }
    var wasCancelled: Bool { lock.withLock { cancellation } }
    func complete(_ value: Bool) { lock.withLock { results.append(value) } }
    func cancelled(_ value: Bool) { lock.withLock { cancellation = value } }
}

@MainActor private final class NotificationContext {
    let suite = "notification.context.\(UUID())"
    let store: IdentityStore
    let inbox: NotificationInbox
    let navigation: AppNavigation
    init() throws {
        let defaults = UserDefaults(suiteName: suite)!
        store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: NotificationVault(), defaults: defaults)
        inbox = NotificationInbox(defaults: defaults); navigation = AppNavigation(defaults: defaults)
    }
    deinit { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
}
@MainActor private final class NotificationVault: SecretStorage {
    var values: [UUID: IdentitySecrets] = [:]
    func read(_ id: UUID) throws -> IdentitySecrets? { values[id] }
    func write(_ value: IdentitySecrets, for id: UUID) throws { values[id] = value }
    func remove(_ id: UUID) throws { values[id] = nil }
}
