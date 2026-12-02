import XCTest
import SwiftData
import UserNotifications
@testable import E1547

@MainActor final class NativeBackupTests: XCTestCase {
    func testBottomSearchPreferenceDefaultsOnAndPreservesExplicitOffAcrossRestoreAndProjectionReplay() throws {
        let fixture = try BackupTestContext()
        XCTAssertTrue(PortablePreferences(defaults: fixture.defaults).bottomSearchBar)
        try fixture.store.writePreference(.boolean(false), key: "search.bottomBar")
        XCTAssertFalse(fixture.defaults.bool(forKey: "search.bottomBar"))
        let backup = try NativeBackupService.snapshot(store: fixture.store)
        XCTAssertFalse(backup.preferences.bottomSearchBar)
        let decoded = try NativeBackup.decode(backup.encoded())
        XCTAssertFalse(decoded.preferences.bottomSearchBar)
        fixture.defaults.removeObject(forKey: "search.bottomBar")
        try PortablePreferences.applyPending(in: fixture.store.persistence, defaults: fixture.defaults)
        XCTAssertNotNil(fixture.defaults.object(forKey: "search.bottomBar"))
        XCTAssertFalse(fixture.defaults.bool(forKey: "search.bottomBar"))
        try fixture.store.replaceLocalData(with: decoded)
        XCTAssertFalse(fixture.defaults.bool(forKey: "search.bottomBar"))

        // Older version-1 backups have no field. Restoring them resets this
        // newly introduced setting to its default instead of retaining false.
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: backup.encoded()) as? [String: Any])
        var preferences = try XCTUnwrap(legacy["preferences"] as? [String: Any])
        preferences.removeValue(forKey: "bottomSearchBar"); legacy["preferences"] = preferences
        let oldBackup = try NativeBackup.decode(JSONSerialization.data(withJSONObject: legacy))
        XCTAssertTrue(oldBackup.preferences.bottomSearchBar)
        try fixture.store.replaceLocalData(with: oldBackup)
        XCTAssertTrue(fixture.defaults.bool(forKey: "search.bottomBar"))
    }
    func testBottomSearchPreferenceRejectsMalformedBackupValuesAndWrongWriteType() throws {
        let fixture = try BackupTestContext()
        let backup = try NativeBackupService.snapshot(store: fixture.store)
        for malformed in ["false", 0, NSNull()] as [Any] {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: backup.encoded()) as? [String: Any])
            var preferences = try XCTUnwrap(object["preferences"] as? [String: Any])
            preferences["bottomSearchBar"] = malformed; object["preferences"] = preferences
            XCTAssertThrowsError(try NativeBackup.decode(JSONSerialization.data(withJSONObject: object))) {
                XCTAssertEqual($0 as? BackupError, .invalid)
            }
        }
        XCTAssertThrowsError(try fixture.store.writePreference(.string("false"), key: "search.bottomBar")) {
            XCTAssertEqual($0 as? NativeAPIError, .validation)
        }
        XCTAssertTrue(PortablePreferences(defaults: fixture.defaults).bottomSearchBar)
    }
    func testRoundTripExcludesSecretsMediaAndLockStateAndRemapsAllOwners() throws {
        let context = try BackupTestContext(), store = context.store
        let identity = try store.save(id: nil, host: "https://custom.example/booru", username: "reader", secrets: IdentitySecrets(apiKey: "NEVER_EXPORT_KEY", headers: ["X-Secret": "NEVER_EXPORT_HEADER"], cookies: [.init(name: "cf_clearance", value: "NEVER_EXPORT_COOKIE", domain: "custom.example", path: "/", expires: nil, secure: true)]))
        store.activate(identity.id)
        try store.saveHomeQuery("cat score:>20", for: identity.id)
        try store.saveBlacklist("gore\n日本語🐾", for: identity.id)
        try store.setPageSize(150, for: identity.id)
        try store.setSavedExpression("cat*", kind: .notify, for: identity.id)
        let repository = FollowRepository(store: store)
        let follow = try XCTUnwrap(repository.all(for: identity.id).first)
        var post = Post(id: 1000, previewURL: URL(string: "https://media.example/NEVER_EXPORT_MEDIA.jpg"), fileURL: URL(string: "https://media.example/original.jpg"), mediaVariants: [])
        post.fileExtension = "jpg"
        _ = try repository.apply(snapshot: follow, posts: [post], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now)
        _ = try HistoryRepository(store: store).add(.init(link: "/posts/1000", category: .items, type: .posts, title: "Text🐾", thumbnails: [post.previewURL!.absoluteString], thumbnailPostIDs: [1000]), identityID: identity.id)
        let queue = NativeTaskRepository(store: store)
        let oldTask = try XCTUnwrap(queue.enqueue(posts: [post], action: .download, identity: identity, upvote: false).first)
        context.defaults.set("DO_NOT_EXPORT_PIN_NAMESPACE", forKey: "privacy.installationID")
        context.defaults.set(true, forKey: "privacy.biometric")
        context.defaults.set(["fr"], forKey: "AppleLanguages")
        XCTAssertEqual(context.defaults.stringArray(forKey: "AppleLanguages"), ["fr"])
        context.defaults.set("dark", forKey: "appearance.theme")
        let original = try NativeBackupService.snapshot(store: store)
        let data = try original.encoded(), text = String(decoding: data, as: UTF8.self)
        for excluded in ["NEVER_EXPORT", "DO_NOT_EXPORT", "AppleLanguages", "privacy.biometric", "apiKey", "cookie", "localFile"] { XCTAssertFalse(text.contains(excluded), excluded) }
        let decoded = try NativeBackup.decode(data)
        try store.replaceLocalData(with: decoded)
        let restored = try XCTUnwrap(store.active)
        XCTAssertNotEqual(restored.id, identity.id); XCTAssertEqual(restored.host, identity.host); XCTAssertEqual(restored.username, "reader")
        XCTAssertNil(try store.secrets(for: restored.id).apiKey)
        let prefs = try store.preferences(for: restored.id)
        XCTAssertEqual(prefs.homeQuery, "cat score:>20"); XCTAssertEqual(prefs.blacklist, "gore\n日本語🐾"); XCTAssertEqual(prefs.pageSize, 150)
        let restoredFollow = try XCTUnwrap(store.savedExpressions(for: restored.id).first)
        XCTAssertNotEqual(restoredFollow.id, follow.id); XCTAssertEqual(restoredFollow.thumbnailPostID, 1000)
        XCTAssertTrue(try store.requiresNotificationConsent(for: restored.id))
        let restoredTask = try XCTUnwrap(queue.all(identityID: restored.id).first)
        XCTAssertNotEqual(restoredTask.id, oldTask); XCTAssertEqual(restoredTask.status, .paused); XCTAssertEqual(restoredTask.error, .restored)
        XCTAssertNil(restoredTask.fileURL); XCTAssertNil(restoredTask.localFile)
        try queue.resume(identity: restored)
        XCTAssertNil(try queue.claim(identity: restored, downloads: true))
        XCTAssertTrue(context.defaults.bool(forKey: "privacy.biometric"))
        XCTAssertEqual(context.defaults.string(forKey: "privacy.installationID"), "DO_NOT_EXPORT_PIN_NAMESPACE")
        XCTAssertEqual(context.defaults.stringArray(forKey: "AppleLanguages"), ["fr"])
        XCTAssertEqual(context.defaults.string(forKey: "appearance.theme"), "dark")
    }
    func testNewerInvalidOrOrphanedBackupLeavesExistingDataUntouched() throws {
        let context = try BackupTestContext(), original = try NativeBackupService.snapshot(store: context.store)
        let originalID = context.store.activeID
        var newer = original; newer.version = NativeBackup.currentVersion + 1
        XCTAssertThrowsError(try NativeBackup.decode(newer.encoded())) { XCTAssertEqual($0 as? BackupError, .newerVersion) }
        var duplicate = original; duplicate.identities += duplicate.identities
        XCTAssertThrowsError(try context.store.replaceLocalData(with: duplicate))
        var orphan = original; orphan.activeIdentityID = UUID()
        XCTAssertThrowsError(try context.store.replaceLocalData(with: orphan))
        XCTAssertThrowsError(try NativeBackup.decode(Data("SQLite format 3".utf8)))
        XCTAssertEqual(context.store.activeID, originalID)
        XCTAssertEqual(context.store.identities.count, original.identities.count)
    }
    func testReplacementContextRollbackKeepsAllOriginalRows() throws {
        let fixture = try BackupTestContext(), store = fixture.store
        let identity = try XCTUnwrap(store.active)
        try store.setSavedExpression("cat", kind: .bookmark, for: identity.id)
        let backup = try NativeBackupService.snapshot(store: store)
        let transaction = ModelContext(store.persistence); transaction.autosaveEnabled = false
        _ = try NativeBackupService.replaceRecords(backup, in: transaction)
        transaction.rollback()
        XCTAssertEqual(try ModelContext(store.persistence).fetch(FetchDescriptor<IdentityRecord>()).map(\.id), [identity.id])
        XCTAssertEqual(try store.savedExpressions(for: identity.id).map(\.expression), ["cat"])
        XCTAssertEqual(try ModelContext(store.persistence).fetchCount(FetchDescriptor<PreferenceImportRecord>()), 0)
    }
    func testStagedPreferencesReplayAfterDatabaseCommitAndDoNotTouchLock() throws {
        let fixture = try BackupTestContext()
        fixture.defaults.set("blue", forKey: "appearance.theme")
        let values = PortablePreferences(defaults: fixture.defaults)
        fixture.defaults.set("light", forKey: "appearance.theme")
        fixture.defaults.set(true, forKey: "privacy.hideSwitcher")
        let id = try XCTUnwrap(fixture.store.activeID)
        let transaction = ModelContext(fixture.store.persistence)
        transaction.insert(PreferenceImportRecord(payload: try JSONEncoder().encode(values), activeIdentityID: id))
        try transaction.save()
        let reopened = try IdentityStore(container: fixture.store.persistence, vault: fixture.vault, defaults: fixture.defaults)
        XCTAssertEqual(reopened.activeID, id)
        XCTAssertEqual(fixture.defaults.string(forKey: "appearance.theme"), "blue")
        XCTAssertTrue(fixture.defaults.bool(forKey: "privacy.hideSwitcher"))
        XCTAssertEqual(try ModelContext(fixture.store.persistence).fetchCount(FetchDescriptor<PreferenceImportRecord>()), 1, "Keep the durable projection after asynchronous UserDefaults publication")
    }
    func testPageSizeOverrideSurvivesProfilePullAndRemainsIdentityScoped() throws {
        let fixture = try BackupTestContext(), store = fixture.store, first = try XCTUnwrap(store.active)
        let second = try store.save(id: nil, host: "https://another.example", username: nil, secrets: IdentitySecrets())
        try store.setPageSize(150, for: first.id)
        try store.apply(AccountProfile(id: 7, name: "reader", avatarID: nil, hasCroppedAvatar: false, blacklist: nil, pageSize: 50, level: 20, levelName: "Member"), to: first.id)
        XCTAssertEqual(try store.preferences(for: first.id).pageSize, 150)
        XCTAssertEqual(try store.preferences(for: second.id).pageSize, 75)
        try store.setPageSize(nil, for: first.id)
        XCTAssertEqual(try store.preferences(for: first.id).pageSize, 50)
        XCTAssertThrowsError(try store.setPageSize(0, for: first.id))
    }
    func testRestoredNotificationConsentDiscardsBacklogUntilExplicitPermission() async throws {
        let fixture = try BackupTestContext(), store = fixture.store, identity = try XCTUnwrap(store.active)
        try store.setSavedExpression("cat", kind: .notify, for: identity.id)
        let repository = FollowRepository(store: store)
        var follow = try XCTUnwrap(repository.all(for: identity.id).first)
        func post(_ id: Int64) -> Post { Post(id: id, previewURL: nil, fileURL: nil, mediaVariants: []) }
        _ = try repository.apply(snapshot: follow, posts: [post(1000)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now, queueNotification: true)
        follow = try XCTUnwrap(repository.current(id: follow.id, identityID: identity.id))
        _ = try repository.apply(snapshot: follow, posts: [post(1001)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now, queueNotification: true)
        let context = ModelContext(store.persistence); context.insert(RestoredPermissionRecord(identityID: identity.id)); try context.save()
        let backend = BackupNotificationBackend(), notifications = FollowNotifications(backend: backend)
        let media = MediaRequestContext(identity: identity, secrets: IdentitySecrets())
        try await notifications.drain(identity: identity, networkRevision: store.networkRevision(for: identity.id), store: store, context: media)
        XCTAssertTrue(backend.deliveries.isEmpty)
        XCTAssertTrue(try FollowNotificationOutbox(store: store).pending(identityID: identity.id).isEmpty)
        await notifications.requestPermission(store: store, identityID: identity.id)
        XCTAssertFalse(try store.requiresNotificationConsent(for: identity.id))
        follow = try XCTUnwrap(repository.current(id: follow.id, identityID: identity.id))
        _ = try repository.apply(snapshot: follow, posts: [post(1002)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now, queueNotification: true)
        try await notifications.drain(identity: identity, networkRevision: store.networkRevision(for: identity.id), store: store, context: media)
        XCTAssertEqual(backend.deliveries.count, 1); XCTAssertEqual(backend.deliveries.first?.payload.postID, 1002)
    }
    func testInvalidBrowsingSaveDoesNotPartiallyChangeHomeQuery() throws {
        let fixture = try BackupTestContext(), store = fixture.store, id = try XCTUnwrap(store.activeID)
        let before = try store.preferences(for: id)
        XCTAssertThrowsError(try store.saveBrowsingPreferences(homeQuery: "uncommitted", pageSizeOverride: 0, for: id))
        XCTAssertEqual(try store.preferences(for: id), before)
        try store.saveBrowsingPreferences(homeQuery: "cat dog", pageSizeOverride: 100, for: id)
        XCTAssertEqual(try store.preferences(for: id).homeQuery, "cat dog")
        XCTAssertEqual(try store.preferences(for: id).pageSize, 100)
    }
    func testCancelledRestorePreservesLogicalOwnerAndOriginalDataForErrorPresentation() async throws {
        let fixture = try BackupTestContext(), store = fixture.store
        let identity = try store.save(id: nil, host: "http://127.0.0.1:18087", username: nil, secrets: IdentitySecrets())
        store.activate(identity.id)
        let session = AccountSession(store: store); session.activate(identity, refreshImmediately: false)
        defer { session.api?.close() }
        let backup = try NativeBackupService.snapshot(store: store)
        let previousIDs = store.identities.map(\.id)
        let task = Task { try await NativeBackupService.restore(backup, store: store, session: session) }
        task.cancel()
        do { try await task.value; XCTFail("Cancelled restore committed") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(session.identity, identity)
        XCTAssertEqual(store.identities.map(\.id), previousIDs)
        XCTAssertEqual(store.activeID, identity.id)
    }
    func testRestoredAccountCannotRetainPreviousCookieOrCustomUserAgent() throws {
        let fixture = try BackupTestContext(), store = fixture.store
        let original = try store.save(id: nil, host: "https://fixture.example", username: "reader", secrets: IdentitySecrets(apiKey: "key", headers: ["User-Agent": "fixture-private-ua"], cookies: [.init(name: "cf_clearance", value: "fixture-private-cookie", domain: "fixture.example", path: "/", expires: nil, secure: true)]))
        store.activate(original.id)
        let session = AccountSession(store: store); session.activate(original, refreshImmediately: false)
        XCTAssertNotNil(session.cookieHeader); XCTAssertEqual(session.effectiveUserAgent, "fixture-private-ua")
        session.invalidateForDataReplacement()
        XCTAssertNil(session.cookieHeader); XCTAssertEqual(session.effectiveUserAgent, AccountSession.userAgent)
        let backup = try NativeBackupService.snapshot(store: store)
        try store.replaceLocalData(with: backup)
        session.activate(try XCTUnwrap(store.active), refreshImmediately: false)
        XCTAssertEqual(session.state, .failed(.authentication)); XCTAssertNil(session.api)
        XCTAssertNil(session.cookieHeader); XCTAssertEqual(session.effectiveUserAgent, AccountSession.userAgent)
    }
    func testDurableProjectionRecoversLostDefaultsAndPreservesLaterEditsAndActiveAccount() throws {
        let fixture = try BackupTestContext(), store = fixture.store
        let backup = try NativeBackupService.snapshot(store: store)
        try store.replaceLocalData(with: backup)
        try store.writePreference(.string("timeline"), key: "posts.layout")
        try store.writePreference(.string("blue"), key: "appearance.theme")
        try store.writePreference(.boolean(false), key: "media.muted")
        let next = try store.save(id: nil, host: "https://other.example", username: nil, secrets: IdentitySecrets())
        XCTAssertTrue(store.activate(next.id))
        // Simulate loss of all asynchronously published defaults after the DB
        // commits. The replay source includes subsequent user changes.
        for key in ["posts.layout", "appearance.theme", "media.muted", "identity.active"] { fixture.defaults.removeObject(forKey: key) }
        let reopened = try IdentityStore(container: store.persistence, vault: fixture.vault, defaults: fixture.defaults)
        XCTAssertEqual(reopened.activeID, next.id)
        XCTAssertEqual(fixture.defaults.string(forKey: "posts.layout"), "timeline")
        XCTAssertEqual(fixture.defaults.string(forKey: "appearance.theme"), "blue")
        XCTAssertFalse(fixture.defaults.bool(forKey: "media.muted"))
        XCTAssertTrue(try NativeBackupService.snapshot(store: reopened).preferences.valid)
        XCTAssertThrowsError(try reopened.writePreference(.string("invalid"), key: "appearance.theme"))
        XCTAssertEqual(fixture.defaults.string(forKey: "appearance.theme"), "blue")
        XCTAssertThrowsError(try reopened.writePreference(.string("unwanted"), key: "privacy.installationID"))
    }
    func testFreshPreferenceWriteCreatesProjectionWithoutImport() throws {
        let fixture = try BackupTestContext()
        try fixture.store.writePreference(.boolean(true), key: "posts.upvoteFavorites")
        fixture.defaults.removeObject(forKey: "posts.upvoteFavorites")
        try PortablePreferences.applyPending(in: fixture.store.persistence, defaults: fixture.defaults)
        XCTAssertTrue(fixture.defaults.bool(forKey: "posts.upvoteFavorites"))
    }
    func testDeveloperUnlockRequiresSevenTapsWithoutTwoSecondInactivity() {
        var unlock = DeveloperUnlock(); let date = Date.now
        for index in 0..<6 { XCTAssertFalse(unlock.tap(at: date.addingTimeInterval(Double(index) / 10))) }
        XCTAssertFalse(unlock.tap(at: date.addingTimeInterval(3)))
        for index in 1..<6 { XCTAssertFalse(unlock.tap(at: date.addingTimeInterval(3 + Double(index) / 10))) }
        XCTAssertTrue(unlock.tap(at: date.addingTimeInterval(3.7)))
        XCTAssertNil(NativeProductConfiguration.current.releases)
        XCTAssertNil(NativeProductConfiguration.current.support)
    }
}
@MainActor private final class BackupTestContext {
    let defaults: UserDefaults
    let vault = BackupTestVault()
    let store: IdentityStore
    init() throws {
        defaults = UserDefaults(suiteName: "backup.tests." + UUID().uuidString)!
        store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: vault, defaults: defaults)
    }
}
@MainActor private final class BackupTestVault: SecretStorage {
    private var entries: [UUID: IdentitySecrets] = [:]
    func read(_ identityID: UUID) throws -> IdentitySecrets? { entries[identityID] }
    func write(_ secrets: IdentitySecrets, for identityID: UUID) throws { entries[identityID] = secrets }
    func remove(_ identityID: UUID) throws { entries[identityID] = nil }
}

@MainActor private final class BackupNotificationBackend: FollowNotificationBackend {
    var deliveries: [FollowNotificationDelivery] = []
    func requestPermission() async {}
    func authorization() async -> Int { UNAuthorizationStatus.authorized.rawValue }
    func identifiers() async -> [String] { deliveries.map { $0.payload.identifier } }
    func remove(_ identifiers: [String]) { deliveries.removeAll { identifiers.contains($0.payload.identifier) } }
    func add(_ delivery: FollowNotificationDelivery) async throws { deliveries.append(delivery) }
}
