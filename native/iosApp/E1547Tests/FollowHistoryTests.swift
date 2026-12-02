import XCTest
import SwiftData
@testable import E1547

@MainActor final class FollowHistoryTests: XCTestCase {
    func testDueBaselineUnseenThumbnailAndMonotonicRead() throws {
        let context = try FollowHistoryContext()
        let id = context.first.id, now = Date(timeIntervalSince1970: 10_000)
        try context.store.setSavedExpression("cat", kind: .notify, for: id)
        let original = try XCTUnwrap(context.follows.all(for: id).first)
        XCTAssertTrue(original.isDue(at: now))
        let baseline = try XCTUnwrap(context.follows.apply(snapshot: original, posts: [post(100)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: now))
        XCTAssertEqual(baseline.after.unseenCount, 0)
        XCTAssertFalse(baseline.after.isDue(at: now.addingTimeInterval(3600)))
        XCTAssertTrue(baseline.after.isDue(at: now.addingTimeInterval(3601)))
        let updated = try XCTUnwrap(context.follows.apply(snapshot: baseline.after, posts: (101...108).map { post(Int64($0)) } + [post(108)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: now.addingTimeInterval(601)))
        XCTAssertEqual(updated.newCount, 8); XCTAssertEqual(updated.after.latestPostID, 108)
        XCTAssertEqual(updated.after.thumbnail, "https://example.test/108.jpg")
        let empty = try XCTUnwrap(context.follows.apply(snapshot: updated.after, posts: [], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: now.addingTimeInterval(602)))
        XCTAssertEqual(empty.after.latestPostID, 108); XCTAssertEqual(empty.after.unseenCount, 8)
        XCTAssertEqual(empty.after.thumbnail, updated.after.thumbnail)
        XCTAssertEqual(empty.after.updatedAt, updated.after.updatedAt)
        _ = try context.follows.markRead(expression: "cat", posts: [post(1)], pool: nil, identityID: id)
        let read = try XCTUnwrap(context.follows.current(id: original.id, identityID: id))
        XCTAssertEqual(read.latestPostID, 108); XCTAssertEqual(read.unseenCount, 0)
        let late = try XCTUnwrap(context.follows.apply(snapshot: updated.after, posts: [post(108)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: now.addingTimeInterval(602)))
        XCTAssertEqual(late.after.unseenCount, 0, "An in-flight sync must re-read the foreground visit")
    }

    func testBalancedTimelineSkipsEmptyGroupWithoutEndingOtherGroup() async throws {
        let context = try FollowHistoryContext()
        for index in 0..<41 { try context.store.setSavedExpression("tag_\(index)", kind: .update, for: context.first.id) }
        try context.store.setSavedExpression("cat dog", kind: .notify, for: context.first.id)
        try context.store.setSavedExpression("pool:42", kind: .update, for: context.first.id)
        try context.store.setSavedExpression("bookmark", kind: .bookmark, for: context.first.id)
        let values = try context.follows.all(for: context.first.id)
        XCTAssertEqual(FollowLogic.timelineGroups(values).map(\.count), [21, 20])
        let remote = FollowFixture()
        remote.responses = [PostPage(posts: [], page: 1, rawCount: 0), PostPage(posts: [post(5)], page: 1, rawCount: 1), PostPage(posts: [post(4)], page: 2, rawCount: 1), PostPage(posts: [], page: 3, rawCount: 0)]
        let timeline = TimelinePosts(records: values, service: remote)
        let first = try await timeline.posts(page: 1, limit: 75, query: [:])
        XCTAssertEqual(first.page, 2); XCTAssertEqual(first.posts.map(\.id), [5])
        let second = try await timeline.posts(page: first.page + 1, limit: 75, query: [:])
        XCTAssertEqual(second.page, 4); XCTAssertEqual(second.posts.map(\.id), [4])
        let end = try await timeline.posts(page: second.page + 1, limit: 75, query: [:])
        XCTAssertEqual(end.rawCount, 0)
        XCTAssertEqual(remote.requests.map(\.page), [1, 1, 2, 3])
        XCTAssertEqual(remote.requests.map { $0.query["tags"]?.split(separator: " ").count }, [21, 20, 20, 20])
    }

    func testSyncAliasesBeforeDenylistAndIgnoresDeletedIdentityLateResult() async throws {
        let context = try FollowHistoryContext()
        try context.store.setSavedExpression("old_tag", kind: .notify, for: context.first.id)
        try context.store.saveBlacklist("blocked", for: context.first.id)
        let remote = FollowFixture()
        var first = post(5); first.tags = ["general": ["new_tag", "blocked"]]
        var second = post(4); second.tags = ["general": ["new_tag"]]
        remote.responses = [PostPage(posts: [first, second], page: 1, rawCount: 2)]
        remote.aliasValues = [.init(antecedent: "old_tag", consequent: "wrong", status: "deleted"), .init(antecedent: "old_tag", consequent: "new_tag", status: "active")]
        let events = try await FollowSyncEngine(identity: context.first, repository: context.follows, remote: remote, minimumStep: .zero).run()
        XCTAssertEqual(events.first?.after.latestPostID, 4); XCTAssertEqual(events.first?.after.alias, "new_tag")
        XCTAssertEqual(remote.aliasRequests, ["old_tag"])
        remote.responses = [PostPage(posts: [second], page: 1, rawCount: 1)]
        remote.beforeReturn = { try context.store.remove(context.first) }
        do {
            _ = try await FollowSyncEngine(identity: context.first, repository: context.follows, remote: remote, minimumStep: .zero).run(force: true)
            XCTFail("Deleted identity must reject the completed request")
        } catch is CancellationError { }
        XCTAssertTrue(try context.follows.all(for: context.first.id).isEmpty)
    }

    func testForceResetAndReadAreIdentityScopedAndBookmarksStayUndue() throws {
        let context = try FollowHistoryContext()
        for identity in [context.first, context.second] {
            for kind in [SavedExpression.Kind.notify, .bookmark] {
                try context.store.setSavedExpression(kind.rawValue, kind: kind, for: identity.id)
            }
            for value in try context.follows.all(for: identity.id) {
                _ = try context.follows.apply(snapshot: value, posts: [post(1)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now)
            }
        }
        try context.follows.forceReset(for: context.first.id)
        XCTAssertNil(try context.follows.all(for: context.first.id).first { $0.kind == .notify }?.updatedAt)
        XCTAssertNotNil(try context.follows.all(for: context.first.id).first { $0.kind == .bookmark }?.updatedAt)
        XCTAssertTrue(try context.follows.all(for: context.second.id).allSatisfy { $0.updatedAt != nil })
        XCTAssertFalse(try XCTUnwrap(context.follows.all(for: context.first.id).first { $0.kind == .bookmark }).isDue(at: .distantFuture))
    }

    func testHistoryDuplicateWindowIsolationAndFiltersBeforePaging() throws {
        let context = try FollowHistoryContext(), now = Date.now
        var request = HistoryRequest(visitedAt: now, link: "/posts/1", category: .items, type: .posts, title: "Cat", subtitle: "Furry", thumbnails: ["a", "b"])
        XCTAssertTrue(try context.history.add(request, identityID: context.first.id, now: now))
        request.visitedAt = now.addingTimeInterval(179)
        XCTAssertFalse(try context.history.add(request, identityID: context.first.id, now: request.visitedAt))
        XCTAssertTrue(try context.history.add(request, identityID: context.second.id, now: request.visitedAt))
        XCTAssertEqual(try context.history.page(identityID: context.first.id, page: 1).first?.request.visitedAt, now)
        request.visitedAt = now.addingTimeInterval(180)
        XCTAssertTrue(try context.history.add(request, identityID: context.first.id, now: request.visitedAt))
        request.thumbnails.reverse()
        XCTAssertTrue(try context.history.add(request, identityID: context.first.id, now: request.visitedAt))
        for index in 0..<8 {
            let value = HistoryRequest(visitedAt: now.addingTimeInterval(Double(200 + index)), link: "/posts/\(index + 10)", category: index.isMultiple(of: 2) ? .searches : .items, type: .posts, title: "CÁT \(index)", subtitle: "Furry")
            try context.history.add(value, identityID: context.first.id, now: value.visitedAt)
        }
        let filter = HistoryFilter(title: "cat", subtitle: "furr", link: "/posts", categories: [.searches], types: [.posts])
        XCTAssertEqual(try context.history.page(identityID: context.first.id, page: 1, size: 2, filter: filter).map(\.request.title), ["CÁT 6", "CÁT 4"])
        XCTAssertEqual(try context.history.page(identityID: context.first.id, page: 2, size: 2, filter: filter).map(\.request.title), ["CÁT 2", "CÁT 0"])
        XCTAssertTrue(try context.history.page(identityID: context.first.id, page: 3, size: 2, filter: filter).isEmpty)
        try context.history.setPreferences(.init(recording: false, trim: false), for: context.first.id)
        XCTAssertFalse(try context.history.add(request, identityID: context.first.id))
    }

    func testHistoryRetentionIsIntersectionAndPreservesOtherIdentity() throws {
        let context = try FollowHistoryContext(), now = Date.now
        let db = ModelContext(context.store.persistence)
        for index in 0..<5002 {
            let request = HistoryRequest(visitedAt: now.addingTimeInterval(-Double(index)), link: "/posts/\(index)", category: .items, type: .posts)
            db.insert(HistoryRecord(identityID: context.first.id, request: request))
        }
        let old = HistoryRequest(visitedAt: now.addingTimeInterval(-90 * 86400), link: "/posts/old", category: .items, type: .posts)
        db.insert(HistoryRecord(identityID: context.first.id, request: old)); db.insert(HistoryRecord(identityID: context.second.id, request: old))
        try db.save(); try context.history.trim(identityID: context.first.id, now: now)
        XCTAssertEqual(try context.history.page(identityID: context.first.id, page: 1, size: 6000).count, 5000)
        XCTAssertEqual(try context.history.page(identityID: context.second.id, page: 1).count, 1)
    }

    func testV2MigrationToCurrentPreservesSavedMetadataAndAddsHistory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("v2.store"), identityID = UUID()
        try makeV2Store(url: url, identityID: identityID)
        let schema = Schema(versionedSchema: NativeSchemaV8.self)
        let container = try ModelContainer(for: schema, migrationPlan: NativeMigrationPlan.self, configurations: ModelConfiguration(schema: schema, url: url))
        let context = ModelContext(container)
        let row = try XCTUnwrap(context.fetch(FetchDescriptor<SavedExpressionRecord>()).first)
        XCTAssertEqual(row.identityID, identityID); XCTAssertEqual(row.latestPostID, 500); XCTAssertEqual(row.unseenCount, 8)
        context.insert(HistoryRecord(identityID: identityID, request: .init(link: "/posts/500", category: .items, type: .posts)))
        try context.save()
        XCTAssertEqual(try context.fetch(FetchDescriptor<HistoryRecord>()).count, 1)
    }
    func testCredentialEditAndCancellationFenceCompletedRemoteReads() async throws {
        let context = try FollowHistoryContext()
        try context.store.setSavedExpression("cat", kind: .update, for: context.first.id)
        let remote = FollowFixture()
        var value = post(10); value.tags = ["general": ["cat"]]
        remote.responses = [PostPage(posts: [value], page: 1, rawCount: 1)]
        remote.beforeReturn = { try context.store.updateSecrets(IdentitySecrets(headers: ["X-Private-Key": "changed"]), for: context.first.id) }
        do {
            _ = try await FollowSyncEngine(identity: context.first, repository: context.follows, remote: remote, minimumStep: .zero).run()
            XCTFail("A changed credential context must reject the old response")
        } catch is CancellationError { }
        XCTAssertNil(try context.follows.all(for: context.first.id).first?.latestPostID)
        let suspended = SuspendedFollowFixture()
        let task = Task { try await FollowSyncEngine(identity: context.first, repository: context.follows, remote: suspended, minimumStep: .zero).run() }
        while suspended.continuation == nil { await Task.yield() }
        task.cancel()
        suspended.continuation?.resume(returning: PostPage(posts: [value], page: 1, rawCount: 1)); suspended.continuation = nil
        do { _ = try await task.value; XCTFail("Cancellation must reject an uncooperative late response") }
        catch is CancellationError { }
        XCTAssertNil(try context.follows.all(for: context.first.id).first?.updatedAt)
    }

    func testMultilineMovesKindsPreservesMetadataAndRejectsConflictingDuplicateAtomically() throws {
        let context = try FollowHistoryContext()
        try context.store.setSavedExpression("cat", kind: .update, for: context.first.id)
        let first = try XCTUnwrap(context.follows.all(for: context.first.id).first)
        _ = try context.follows.apply(snapshot: first, posts: [post(10)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: .now)
        try context.follows.replaceGroups([.notify: "cat\n 日本語_tag\ncat", .update: "", .bookmark: "pool:42"], identityID: context.first.id)
        let values = try context.follows.all(for: context.first.id)
        XCTAssertEqual(values.count, 3)
        XCTAssertEqual(values.first { $0.expression == "cat" }?.id, first.id)
        XCTAssertEqual(values.first { $0.expression == "cat" }?.latestPostID, 10)
        XCTAssertEqual(values.first { $0.expression == "cat" }?.kind, .notify)
        XCTAssertThrowsError(try context.follows.replaceGroups([.notify: "cat", .bookmark: "cat"], identityID: context.first.id))
        XCTAssertEqual(try context.follows.all(for: context.first.id), values)
    }
    func testFollowLookupsByTagTextIgnoreCase() throws {
        let context = try FollowHistoryContext(), id = context.first.id
        try context.store.setSavedExpression("Wolf", kind: .update, for: id)
        let wolf = try XCTUnwrap(context.follows.all(for: id).first)
        try context.store.setSavedExpression("wolf", kind: .notify, for: id)
        XCTAssertEqual(try context.follows.all(for: id).map(\.id), [wolf.id], "Following a case variant resolves to the existing follow")
        XCTAssertEqual(try context.follows.all(for: id).first?.expression, "Wolf")
        XCTAssertEqual(try context.follows.all(for: id).first?.kind, .notify)
        XCTAssertEqual(SavedExpression.lookup("WOLF", in: try context.follows.all(for: id), text: \.expression)?.id, wolf.id)
        XCTAssertEqual(try context.follows.markRead(expression: "wOlF", posts: [], pool: nil, identityID: id), [wolf.id])
        try context.store.setSavedExpression("cat", kind: .update, for: id)
        let cat = try XCTUnwrap(context.follows.all(for: id).first { $0.expression == "cat" })
        XCTAssertThrowsError(try context.follows.update(id: cat.id, identityID: id, expression: "WOLF", title: nil, kind: .update))
        try context.follows.update(id: cat.id, identityID: id, expression: "Cat", title: nil, kind: .update)
        try context.store.setSavedExpression("CAT", kind: nil, for: id)
        XCTAssertEqual(try context.follows.all(for: id).map(\.id), [wolf.id])
        // A case variant saved before lookups ignored case keeps its exact match.
        let db = ModelContext(context.store.persistence)
        db.insert(SavedExpressionRecord(identityID: id, expression: "wolf", kind: .bookmark)); try db.save()
        let legacy = try XCTUnwrap(context.follows.all(for: id).first { $0.expression == "wolf" })
        XCTAssertEqual(SavedExpression.lookup("wolf", in: try context.follows.all(for: id), text: \.expression)?.id, legacy.id)
        XCTAssertEqual(SavedExpression.lookup("Wolf", in: try context.follows.all(for: id), text: \.expression)?.id, wolf.id)
    }
    func testLegacyCaseVariantFollowsStayEditableAndReAddingResolvesToTheExistingFollow() throws {
        let context = try FollowHistoryContext(), id = context.first.id
        try context.store.setSavedExpression("Wolf", kind: .update, for: id)
        // Exact lookups created case variants before lookups ignored case.
        let db = ModelContext(context.store.persistence)
        db.insert(SavedExpressionRecord(identityID: id, expression: "wolf", kind: .bookmark)); try db.save()
        let values = try context.follows.all(for: id)
        let upper = try XCTUnwrap(values.first { $0.expression == "Wolf" }), lower = try XCTUnwrap(values.first { $0.expression == "wolf" })
        try context.follows.update(id: lower.id, identityID: id, expression: "wolf", title: "Lower", kind: .notify)
        try context.follows.update(id: upper.id, identityID: id, expression: " Wolf ", title: "Upper", kind: .bookmark)
        XCTAssertEqual(try context.follows.current(id: lower.id, identityID: id).map { [$0.title, $0.kind.rawValue] }, ["Lower", SavedExpression.Kind.notify.rawValue])
        XCTAssertEqual(try context.follows.current(id: upper.id, identityID: id).map { [$0.title, $0.kind.rawValue] }, ["Upper", SavedExpression.Kind.bookmark.rawValue])
        XCTAssertThrowsError(try context.follows.update(id: lower.id, identityID: id, expression: "WOLF", title: nil, kind: .notify),
                             "Renaming into another follow's text is still a conflict")
        try context.follows.add("wolf", title: "Again", kind: .update, identityID: id)
        XCTAssertEqual(try context.follows.all(for: id).map(\.id), [upper.id, lower.id])
        XCTAssertEqual(try context.follows.current(id: lower.id, identityID: id).map { [$0.title, $0.kind.rawValue] }, ["Again", SavedExpression.Kind.update.rawValue])
        XCTAssertEqual(try context.follows.current(id: upper.id, identityID: id)?.title, "Upper")
        // A single case variant takes the added type and title too.
        try context.store.setSavedExpression("Fox", kind: .bookmark, for: id)
        try context.follows.add(" fox ", title: "Red", kind: .notify, identityID: id)
        let fox = try XCTUnwrap(context.follows.all(for: id).last)
        XCTAssertEqual([fox.expression, fox.title, fox.kind.rawValue], ["Fox", "Red", SavedExpression.Kind.notify.rawValue])
        XCTAssertEqual(try context.follows.all(for: id).count, 3)
    }
    func testPreviewTracksItsActualPostAcrossNewerMissingMediaAndEmptyRefresh() throws {
        let context = try FollowHistoryContext(), now = Date.now
        try context.store.setSavedExpression("cat", kind: .notify, for: context.first.id)
        let original = try XCTUnwrap(context.follows.all(for: context.first.id).first)
        _ = try context.follows.apply(snapshot: original, posts: [post(100)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: now)
        let noMedia = Post(id: 101, previewURL: nil, fileURL: nil, mediaVariants: [])
        let next = try XCTUnwrap(context.follows.apply(snapshot: original, posts: [noMedia, post(100)], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: now))
        XCTAssertEqual(next.after.latestPostID, 101); XCTAssertEqual(next.after.thumbnailPostID, 100)
        XCTAssertEqual(next.after.thumbnail, "https://example.test/100.jpg")
        let empty = try XCTUnwrap(context.follows.apply(snapshot: next.after, posts: [], alias: nil, aliasChanged: false, pool: nil, missingPool: false, now: now))
        XCTAssertEqual(empty.after.thumbnailPostID, 100)
        let persisted = try XCTUnwrap(context.store.savedExpressions(for: context.first.id).first)
        XCTAssertEqual(persisted.thumbnailPostID, 100, "The consumer must request metadata for the preview owner, not latest101")
        let newer = Post(id: 103, previewURL: nil, fileURL: nil, mediaVariants: [])
        _ = try context.follows.markRead(expression: "cat", posts: [newer, post(102)], pool: nil, identityID: context.first.id)
        let read = try XCTUnwrap(context.follows.all(for: context.first.id).first)
        XCTAssertEqual(read.latestPostID, 103); XCTAssertEqual(read.thumbnailPostID, 102)
        try context.follows.update(id: read.id, identityID: context.first.id, expression: "dog", title: nil, kind: .notify)
        XCTAssertNil(try context.follows.all(for: context.first.id).first?.thumbnailPostID)
        XCTAssertTrue(try ModelContext(context.store.persistence).fetch(FetchDescriptor<FollowThumbnailRecord>()).isEmpty)
    }

    func testV4MigrationKeepsExistingPreviewWithoutLoadingAnUnverifiedURL() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("v4.store"), identityID = UUID()
        try makeV4Store(url: url, identityID: identityID)
        let schema = Schema(versionedSchema: NativeSchemaV8.self)
        let container = try ModelContainer(for: schema, migrationPlan: NativeMigrationPlan.self, configurations: ModelConfiguration(schema: schema, url: url))
        let context = ModelContext(container)
        let row = try XCTUnwrap(context.fetch(FetchDescriptor<SavedExpressionRecord>()).first)
        XCTAssertEqual(row.latestPostID, 101); XCTAssertEqual(row.thumbnail, "https://example.test/100.jpg")
        XCTAssertTrue(try context.fetch(FetchDescriptor<FollowThumbnailRecord>()).isEmpty)
        XCTAssertTrue(try XCTUnwrap(context.fetch(FetchDescriptor<BlacklistOwnershipRecord>()).first).localOverride)
        try FollowThumbnailStorage.update(record: row, post: post(100), in: context); try context.save()
        XCTAssertEqual(try context.fetch(FetchDescriptor<FollowThumbnailRecord>()).first?.postID, 100)
    }
    private func makeV4Store(url: URL, identityID: UUID) throws {
        let schema = Schema(versionedSchema: NativeSchemaV4.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        let context = ModelContext(container)
        context.insert(IdentityRecord(id: identityID, host: "https://e926.net", username: nil))
        let row = SavedExpressionRecord(identityID: identityID, expression: "cat", kind: .notify)
        row.latestPostID = 101; row.thumbnail = "https://example.test/100.jpg"; context.insert(row)
        context.insert(BlacklistOwnershipRecord(identityID: identityID, localOverride: true))
        try context.save()
    }
    private func makeV2Store(url: URL, identityID: UUID) throws {
        let schema = Schema(versionedSchema: NativeSchemaV2.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        let context = ModelContext(container)
        context.insert(IdentityRecord(id: identityID, host: "https://e926.net", username: nil))
        let row = SavedExpressionRecord(identityID: identityID, expression: "cat", kind: .notify)
        row.latestPostID = 500; row.unseenCount = 8; context.insert(row); try context.save()
    }
    private func post(_ id: Int64) -> Post { Post(id: id, previewURL: URL(string: "https://example.test/\(id).jpg"), fileURL: nil, mediaVariants: []) }
}

@MainActor private final class SuspendedFollowFixture: FollowRemote {
    var continuation: CheckedContinuation<PostPage, Never>?
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
        await withCheckedContinuation { continuation = $0 }
    }
    func aliases(tag: String) async throws -> [NativeTagAlias] { [] }
    func pool(id: Int64) async throws -> NativePool { throw NativeAPIError.http(status: 404) }
}

@MainActor private final class FollowHistoryContext {
    let suite = "follow.history.tests.\(UUID())"
    let store: IdentityStore
    let first: Identity
    let second: Identity
    let follows: FollowRepository
    let history: HistoryRepository
    init() throws {
        let defaults = UserDefaults(suiteName: suite)!
        store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: FollowVault(), defaults: defaults)
        first = store.active!
        second = try store.save(id: nil, host: "https://example.test", username: nil, secrets: IdentitySecrets())
        follows = FollowRepository(store: store); history = HistoryRepository(store: store)
    }
    deinit { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
}
@MainActor private final class FollowVault: SecretStorage {
    var values: [UUID: IdentitySecrets] = [:]
    func read(_ id: UUID) throws -> IdentitySecrets? { values[id] }
    func write(_ value: IdentitySecrets, for id: UUID) throws { values[id] = value }
    func remove(_ id: UUID) throws { values[id] = nil }
}
@MainActor private final class FollowFixture: FollowRemote, PostServing {
    struct Request { let page: Int; let limit: Int; let query: [String: String] }
    var requests: [Request] = []
    var responses: [PostPage] = []
    var aliasValues: [NativeTagAlias] = []
    var aliasRequests: [String] = []
    var beforeReturn: (() throws -> Void)?
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
        requests.append(Request(page: page, limit: limit, query: query))
        try beforeReturn?()
        return responses.removeFirst()
    }
    func aliases(tag: String) async throws -> [NativeTagAlias] { aliasRequests.append(tag); return aliasValues }
    func pool(id: Int64) async throws -> NativePool { throw NativeAPIError.http(status: 404) }
    func post(id: Int64) async throws -> Post { throw NativeAPIError.http(status: 404) }
}
