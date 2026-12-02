import XCTest
import SwiftData
@testable import E1547

@MainActor final class BlacklistOwnershipTests: XCTestCase {
    func testLocalOwnershipSurvivesStoreRecreationAndOrdinaryProfileRefresh() throws {
        let suite = "blacklist.ownership.\(UUID())", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = try NativeSchema.container(inMemory: true), vault = OwnershipVault()
        let store = try IdentityStore(container: container, vault: vault, defaults: defaults)
        let identity = try store.save(id: nil, host: "https://example.test", username: "reader", secrets: IdentitySecrets(apiKey: "test-key"))
        let second = try XCTUnwrap(store.active)
        try store.apply(profile("server"), to: identity.id)
        try store.saveBlacklist("日本語_tag\nuser:42", for: identity.id)
        let restored = try IdentityStore(container: container, vault: vault, defaults: defaults)
        try restored.apply(profile("new server"), to: identity.id)
        XCTAssertEqual(try restored.preferences(for: identity.id).blacklist, "日本語_tag\nuser:42")
        XCTAssertTrue(try restored.blacklistIsLocal(for: identity.id))
        XCTAssertFalse(try restored.blacklistIsLocal(for: second.id))
        try restored.apply(profile("pulled"), to: identity.id, replaceBlacklist: true)
        XCTAssertEqual(try restored.preferences(for: identity.id).blacklist, "pulled")
        XCTAssertFalse(try restored.blacklistIsLocal(for: identity.id))
        try restored.apply(profile("later server"), to: identity.id)
        XCTAssertEqual(try restored.preferences(for: identity.id).blacklist, "later server")
        try restored.remove(identity)
        XCTAssertFalse(try restored.blacklistIsLocal(for: identity.id))
    }

    func testV3DiskMigrationKeepsHistoryPreferencesAndRules() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("v3.store"), identityID = UUID()
        try createV3(url: url, identityID: identityID)
        let schema = Schema(versionedSchema: NativeSchemaV8.self)
        let container = try ModelContainer(for: schema, migrationPlan: NativeMigrationPlan.self, configurations: ModelConfiguration(schema: schema, url: url))
        let context = ModelContext(container)
        XCTAssertEqual(try context.fetch(FetchDescriptor<AccountPreferencesRecord>()).first?.blacklist, "日本語_tag")
        XCTAssertEqual(try context.fetch(FetchDescriptor<HistoryRecord>()).first?.link, "/posts/1000")
        let preferences = try XCTUnwrap(context.fetch(FetchDescriptor<HistoryPreferencesRecord>()).first)
        XCTAssertFalse(preferences.recording); XCTAssertTrue(preferences.trim)
        XCTAssertTrue(try context.fetch(FetchDescriptor<BlacklistOwnershipRecord>()).isEmpty)
        context.insert(BlacklistOwnershipRecord(identityID: identityID, localOverride: true)); try context.save()
        XCTAssertTrue(try XCTUnwrap(context.fetch(FetchDescriptor<BlacklistOwnershipRecord>()).first).localOverride)
    }
    private func createV3(url: URL, identityID: UUID) throws {
        let schema = Schema(versionedSchema: NativeSchemaV3.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        let context = ModelContext(container)
        context.insert(IdentityRecord(id: identityID, host: "https://e926.net", username: nil))
        let account = AccountPreferencesRecord(identityID: identityID); account.blacklist = "日本語_tag"; context.insert(account)
        context.insert(HistoryRecord(identityID: identityID, request: .init(link: "/posts/1000", category: .items, type: .posts)))
        let preferences = HistoryPreferencesRecord(identityID: identityID); preferences.recording = false; preferences.trim = true; context.insert(preferences)
        try context.save()
    }
    private func profile(_ rules: String) -> AccountProfile {
        AccountProfile(id: 42, name: "reader", avatarID: nil, hasCroppedAvatar: false, blacklist: rules, pageSize: 75, level: 20, levelName: "Member")
    }
}

@MainActor private final class OwnershipVault: SecretStorage {
    var values: [UUID: IdentitySecrets] = [:]
    func read(_ id: UUID) throws -> IdentitySecrets? { values[id] }
    func write(_ value: IdentitySecrets, for id: UUID) throws { values[id] = value }
    func remove(_ id: UUID) throws { values[id] = nil }
}
