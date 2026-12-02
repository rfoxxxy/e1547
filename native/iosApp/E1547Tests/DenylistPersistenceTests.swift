import XCTest
@testable import E1547

@MainActor final class DenylistPersistenceTests: XCTestCase {
    func testAuthenticatedBlockStaysLocalUntilExplicitPushAndFailurePreservesRules() async throws {
        let suite = "denylist.tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: DenylistVault(), defaults: defaults)
        let identity = try store.save(id: nil, host: "http://127.0.0.1:18087", username: "reader",
            secrets: IdentitySecrets(apiKey: "test-key", headers: ["X-Fixture-Session": UUID().uuidString, "X-Fixture-Data": "workflow"]))
        let session = AccountSession(store: store); session.activate(identity)
        defer { session.api?.close() }
        try await ready(session)
        try await session.setBlocked("user:3044", blocked: true)
        XCTAssertTrue(session.isBlocked("user:3044"))
        XCTAssertTrue(try store.preferences(for: identity.id).blacklist.contains("user:3044"))
        let remote = try await XCTUnwrap(session.api).account(username: "reader")
        XCTAssertFalse(remote.blacklist?.contains("user:3044") == true)
        XCTAssertTrue(try store.blacklistIsLocal(for: identity.id))
        session.activate(identity); try await ready(session)
        XCTAssertTrue(session.isBlocked("user:3044"), "Ordinary profile refresh must preserve local rules")
        try await session.updateBlacklist(session.preferences.blacklist)
        let pushed = try await XCTUnwrap(session.api).account(username: "reader")
        XCTAssertTrue(pushed.blacklist?.contains("user:3044") == true)
        XCTAssertFalse(try store.blacklistIsLocal(for: identity.id))

        let failed = try store.save(id: nil, host: "http://127.0.0.1:18087", username: "reader",
            secrets: IdentitySecrets(apiKey: "test-key", headers: ["X-Fixture-Session": UUID().uuidString, "X-Fixture-Data": "workflow", "X-Fixture-Scenario": "fail-write"]))
        session.activate(failed); try await ready(session)
        try await session.setBlocked("user:3051", blocked: true)
        let before = session.preferences.blacklist
        do { try await session.updateBlacklist(before + "\ncat"); XCTFail("Expected rejected blacklist update") } catch { }
        XCTAssertEqual(session.preferences.blacklist, before)
        XCTAssertEqual(try store.preferences(for: failed.id).blacklist, before)
        XCTAssertTrue(try store.preferences(for: identity.id).blacklist.contains("user:3044"))
        XCTAssertFalse(session.isUpdatingBlacklist)
        XCTAssertTrue(try store.blacklistIsLocal(for: failed.id))
    }
    func testGuestBlockIsLocalAndLateOldAccountWriteCannotChangeNewAccountRules() async throws {
        let suite = "denylist.tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: DenylistVault(), defaults: defaults)
        let guest = try store.save(id: nil, host: "http://127.0.0.1:18087", username: nil, secrets: IdentitySecrets())
        let delayed = try store.save(id: nil, host: "http://127.0.0.1:18087", username: "reader",
            secrets: IdentitySecrets(apiKey: "test-key", headers: ["X-Fixture-Session": UUID().uuidString, "X-Fixture-Data": "workflow", "X-Fixture-Scenario": "delayed-write"]))
        let session = AccountSession(store: store); session.activate(guest)
        defer { session.api?.close() }
        try await ready(session)
        try await session.setBlocked("user:42", blocked: true)
        let guestRules = session.preferences.blacklist
        XCTAssertEqual(try store.preferences(for: guest.id).blacklist, guestRules)
        session.activate(delayed); try await ready(session)
        let previous = session.preferences.blacklist
        let task = Task { try await session.updateBlacklist(previous + "\nuser:3044") }
        while !session.isUpdatingBlacklist { await Task.yield() }
        session.activate(guest)
        do { try await task.value; XCTFail("Old session write should be cancelled") } catch { }
        try await ready(session)
        XCTAssertEqual(session.identity?.id, guest.id)
        XCTAssertEqual(session.preferences.blacklist, guestRules)
        XCTAssertEqual(try store.preferences(for: delayed.id).blacklist, previous)
    }
    private func ready(_ session: AccountSession) async throws {
        let until = ContinuousClock.now + .seconds(5)
        while session.state != .ready, ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(session.state, .ready)
    }
}

@MainActor private final class DenylistVault: SecretStorage {
    var values: [UUID: IdentitySecrets] = [:]
    func read(_ id: UUID) throws -> IdentitySecrets? { values[id] }
    func write(_ secrets: IdentitySecrets, for id: UUID) throws { values[id] = secrets }
    func remove(_ id: UUID) throws { values[id] = nil }
}
