import XCTest
import SwiftData
@testable import E1547

@MainActor final class SettingsMigrationTests: XCTestCase {
    func testV7MigrationPreservesQueueAndPreferencesWithoutRewritingOldModels() throws {
        let root = URL.temporaryDirectory.appending(path: "settings-migration-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "v7.store")
        let identity = Identity(id: UUID(), host: "https://e926.net", username: nil)
        let taskID = try makeV7(file: file, identity: identity)
        let schema = Schema(versionedSchema: NativeSchemaV8.self)
        let container = try ModelContainer(for: schema, migrationPlan: NativeMigrationPlan.self, configurations: ModelConfiguration(schema: schema, url: file))
        let context = ModelContext(container)
        let task = try XCTUnwrap(context.fetch(FetchDescriptor<NativeTaskRecord>()).first)
        XCTAssertEqual(task.id, taskID); XCTAssertEqual(task.status, "paused"); XCTAssertTrue(task.requiresReconciliation)
        let preferences = try XCTUnwrap(context.fetch(FetchDescriptor<AccountPreferencesRecord>()).first)
        XCTAssertEqual(preferences.homeQuery, "cat dog"); XCTAssertEqual(preferences.pageSize, 100)
        XCTAssertEqual(preferences.blacklist, "gore\n日本語🐾")
        XCTAssertTrue(try context.fetch(FetchDescriptor<PageSizeOverrideRecord>()).isEmpty)
        XCTAssertTrue(try context.fetch(FetchDescriptor<RestoredPermissionRecord>()).isEmpty)
        context.insert(PageSizeOverrideRecord(identityID: identity.id, pageSize: 150)); try context.save()
        XCTAssertEqual(try context.fetch(FetchDescriptor<PageSizeOverrideRecord>()).first?.pageSize, 150)
    }
    private func makeV7(file: URL, identity: Identity) throws -> UUID {
        let schema = Schema(versionedSchema: NativeSchemaV7.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: file))
        let context = ModelContext(container)
        context.insert(IdentityRecord(id: identity.id, host: identity.host, username: nil))
        let preferences = AccountPreferencesRecord(identityID: identity.id, host: identity.host)
        preferences.pageSize = 100; preferences.homeQuery = "cat dog"; preferences.blacklist = "gore\n日本語🐾"; context.insert(preferences)
        let task = NativeTaskRecord(post: Post(id: 1000, previewURL: nil, fileURL: nil, mediaVariants: []), action: .favorite, identity: identity, upvote: true)
        task.status = "paused"; task.requiresReconciliation = true; context.insert(task)
        try context.save(); return task.id
    }
}
