import XCTest
@testable import E1547

@MainActor final class SessionPostRecoveryTests: XCTestCase {
    func testCookieRecoveryCarriesAcceptedPostStateAndKeepsMutationsUsable() async throws {
        let (store, identity, session) = try await fixture()
        defer { session.api?.close() }
        let api = try XCTUnwrap(session.api)
        try await api.setFavorite(id: 1000, favorite: false)
        let model = PostsModel(service: api, sessionID: session.generation, query: "", blacklist: session.preferences.blacklist, limit: 75)
        model.loadMore(); await model.waitForLoading(); model.selectedID = 1000
        let success = await api.postMutations.favorite(id: 1000, api: api, upvote: true)
        XCTAssertTrue(success)
        let accepted = try XCTUnwrap(api.postMutations.posts[1000])
        XCTAssertTrue(accepted.favorited); XCTAssertEqual(accepted.vote, 1)
        let oldGeneration = session.generation
        try session.acceptCookies([cookie], identityID: identity.id, generation: oldGeneration)
        XCTAssertNotEqual(session.generation, oldGeneration)
        let recovered = try XCTUnwrap(session.api)
        XCTAssertEqual(recovered.postMutations.posts[1000], accepted)
        try await ready(session)
        model.reconnect(service: recovered, sessionID: session.generation, blacklist: session.preferences.blacklist)
        XCTAssertEqual(model.posts.first { $0.id == 1000 }, accepted)
        XCTAssertEqual(model.selectedID, 1000)
        let removed = await recovered.postMutations.favorite(id: 1000, api: recovered, upvote: false)
        XCTAssertTrue(removed, "Preserved gallery actions need entries in the new API's native state store")
        XCTAssertEqual(recovered.postMutations.posts[1000]?.favorited, false)
        let other = try store.save(id: nil, host: "http://127.0.0.1:18087", username: nil, secrets: IdentitySecrets())
        session.activate(other, refreshImmediately: false)
        XCTAssertNil(session.api?.postMutations.posts[1000], "Ordinary account activation must not transfer old vote/favorite state")
    }
    func testCookieRecoveryDoesNotTransferInFlightOptimisticWrite() async throws {
        let (_, identity, session) = try await fixture(scenario: "delayed-write")
        defer { session.api?.close() }
        let api = try XCTUnwrap(session.api)
        _ = try await api.post(id: 1000)
        let stable = try await api.post(id: 1042)
        let pending = Task { await api.postMutations.favorite(id: 1000, api: api, upvote: false) }
        while !api.postMutations.busy.contains(1000) { await Task.yield() }
        try session.acceptCookies([cookie], identityID: identity.id, generation: session.generation)
        XCTAssertNil(session.api?.postMutations.posts[1000])
        XCTAssertEqual(session.api?.postMutations.posts[1042], stable)
        let accepted = await pending.value
        XCTAssertFalse(accepted)
    }
    private var cookie: CloudflareCookie {
        CloudflareCookie(name: "cf_clearance", value: "fixture", domain: "127.0.0.1", path: "/", expires: .now.addingTimeInterval(3600), secure: false)
    }
    private func fixture(scenario: String? = nil) async throws -> (IdentityStore, Identity, AccountSession) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "post-recovery.\(UUID())"))
        let store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: PostRecoveryVault(), defaults: defaults)
        var headers = ["X-Fixture-Session": UUID().uuidString, "X-Fixture-Data": "workflow"]
        headers["X-Fixture-Scenario"] = scenario
        let identity = try store.save(id: nil, host: "http://127.0.0.1:18087", username: "reader", secrets: IdentitySecrets(apiKey: "test-key", headers: headers))
        let session = AccountSession(store: store); session.activate(identity)
        try await ready(session)
        return (store, identity, session)
    }
    private func ready(_ session: AccountSession) async throws {
        let until = ContinuousClock.now + .seconds(5)
        while session.state != .ready, ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(session.state, .ready)
    }
}

@MainActor private final class PostRecoveryVault: SecretStorage {
    var values: [UUID: IdentitySecrets] = [:]
    func read(_ id: UUID) throws -> IdentitySecrets? { values[id] }
    func write(_ secrets: IdentitySecrets, for id: UUID) throws { values[id] = secrets }
    func remove(_ id: UUID) throws { values[id] = nil }
}
