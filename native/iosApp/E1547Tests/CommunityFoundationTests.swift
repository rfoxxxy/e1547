import XCTest
import SwiftData
@testable import E1547

@MainActor final class CommunityFoundationTests: XCTestCase {
    func testAllThirtyThreeReferenceLinks() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "links", withExtension: "json", subdirectory: "behavior"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 33)
        for item in cases {
            let input = try XCTUnwrap(item["input"] as? [String: String])
            let result = ContentLink(try XCTUnwrap(input["url"]))
            if item["expected"] is NSNull { XCTAssertNil(result, input["url"] ?? ""); continue }
            let expected = try XCTUnwrap(item["expected"] as? [String: Any])
            let link = try XCTUnwrap(result, input["url"] ?? "")
            XCTAssertEqual(link.kind.rawValue, expected["type"] as? String, input["url"] ?? "")
            switch link.identifier {
            case .number(let value): XCTAssertEqual(value, (expected["id"] as? NSNumber)?.int64Value)
            case .name(let value): XCTAssertEqual(value, expected["id"] as? String)
            case nil: XCTAssertTrue(expected["id"] is NSNull)
            }
            if let query = expected["query"] as? [String: String] { XCTAssertEqual(link.query, query) }
            else { XCTAssertNil(link.query) }
        }
    }
    func testAttributedQuoteRemovesFirstPriorAttributionAndPreservesOtherBody() {
        let quoted = CommunityQuote.make(body: "[quote]\"old\":/users/1 said:\nold[/quote]\nnew", author: "reader", authorID: 42)
        XCTAssertEqual(quoted, "[quote]\"reader\":/users/42 said:\nnew[/quote]\n")
        XCTAssertEqual(CommunityQuote.make(body: " [b]hello[/b] ", author: "reader", authorID: 42), "[quote]\"reader\":/users/42 said:\n[b]hello[/b][/quote]\n")
        XCTAssertEqual(CommunityQuote.make(body: "[quote]unattributed[/quote]", author: "reader", authorID: 42), "[quote]\"reader\":/users/42 said:\n[quote]unattributed[/quote][/quote]\n")
    }
    func testV1DiskStoreMigratesToCurrentWithoutLosingIdentityPreferencesOrCache() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("migration.store")
        let id = UUID()
        try createV1Store(at: url, identityID: id)
        let schema = Schema(versionedSchema: NativeSchemaV8.self)
        let container = try ModelContainer(for: schema, migrationPlan: NativeMigrationPlan.self, configurations: ModelConfiguration(schema: schema, url: url))
        let context = ModelContext(container)
        let identity = try XCTUnwrap(context.fetch(FetchDescriptor<IdentityRecord>()).first)
        XCTAssertEqual(identity.id, id); XCTAssertEqual(identity.username, "reader")
        let preferences = try XCTUnwrap(context.fetch(FetchDescriptor<AccountPreferencesRecord>()).first)
        XCTAssertEqual(preferences.blacklist, "cat\nuser:42"); XCTAssertEqual(preferences.homeQuery, "score:>=20")
        XCTAssertEqual(try context.fetch(FetchDescriptor<AccountCacheRecord>()).first?.payload, "日本語🐾")
        context.insert(SavedExpressionRecord(identityID: id, expression: "artist_name", kind: .notify))
        try context.save()
        XCTAssertEqual(try context.fetch(FetchDescriptor<SavedExpressionRecord>()).first?.kind, "notify")
    }
    private func createV1Store(at url: URL, identityID: UUID) throws {
        let schema = Schema(versionedSchema: NativeSchema.self)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        let context = ModelContext(container)
        context.insert(IdentityRecord(id: identityID, host: "https://e926.net", username: "reader"))
        let preferences = AccountPreferencesRecord(identityID: identityID)
        preferences.blacklist = "cat\nuser:42"; preferences.homeQuery = "score:>=20"
        context.insert(preferences)
        context.insert(AccountCacheRecord(identityID: identityID, namespace: "fixture", key: "1", payload: "日本語🐾"))
        try context.save()
    }
    func testSavedExpressionsAreTypedIsolatedAndRemovedWithIdentity() throws {
        let suite = "community.tests.\(UUID())", vault = CommunityVault()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: vault, defaults: defaults)
        let first = try XCTUnwrap(store.active)
        let second = try store.save(id: nil, host: "https://e621.net", username: nil, secrets: IdentitySecrets())
        try store.setSavedExpression("cat", kind: .notify, for: first.id)
        try store.setSavedExpression("cat", kind: .bookmark, for: second.id)
        XCTAssertEqual(try store.savedExpressions(for: first.id).first?.kind, .notify)
        XCTAssertEqual(try store.savedExpressions(for: second.id).first?.kind, .bookmark)
        try store.setSavedExpression("cat", kind: .update, for: first.id)
        XCTAssertEqual(try store.savedExpressions(for: first.id).count, 1)
        try store.remove(first)
        XCTAssertTrue(try store.savedExpressions(for: first.id).isEmpty)
        XCTAssertEqual(try store.savedExpressions(for: second.id).count, 1)
    }
}

@MainActor private final class CommunityVault: SecretStorage {
    var values: [UUID: IdentitySecrets] = [:]
    func read(_ id: UUID) throws -> IdentitySecrets? { values[id] }
    func write(_ value: IdentitySecrets, for id: UUID) throws { values[id] = value }
    func remove(_ id: UUID) throws { values[id] = nil }
}
