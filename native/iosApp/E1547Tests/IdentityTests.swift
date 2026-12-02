import XCTest
import SwiftData
import WebKit
@testable import E1547

@MainActor final class IdentityTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "e1547.tests.\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    func testGuestBootstrapAndSelectedIdentitySurviveStoreRecreation() throws {
        let container = try NativeSchema.container(inMemory: true)
        let defaults = defaults(), vault = MemoryVault()
        let store = try IdentityStore(container: container, vault: vault, defaults: defaults)
        XCTAssertEqual(store.active?.host, "https://e926.net")
        XCTAssertNil(store.active?.username)
        let guestPreferences = try store.preferences(for: XCTUnwrap(store.activeID))
        XCTAssertEqual(guestPreferences.blacklist, "young -rating:s\ngore\nscat\nwatersports")
        XCTAssertEqual(guestPreferences.homeQuery, "score:>=20")
        let account = try store.save(id: nil, host: "e621.net", username: "reader", secrets: IdentitySecrets(apiKey: "test-key"))
        store.activate(account.id)
        let restored = try IdentityStore(container: container, vault: vault, defaults: defaults)
        XCTAssertEqual(restored.active, account)
        XCTAssertEqual(try restored.secrets(for: account.id).apiKey, "test-key")
    }

    func testAccountsOnSameAndDifferentHostsKeepOversizedUnicodeAndPreferencesIsolated() throws {
        let container = try NativeSchema.container(inMemory: true)
        let store = try IdentityStore(container: container, vault: MemoryVault(), defaults: defaults())
        let a = try store.save(id: nil, host: "https://e621.net", username: "alice", secrets: IdentitySecrets(apiKey: "a"))
        let b = try store.save(id: nil, host: "https://e621.net", username: "bob", secrets: IdentitySecrets(apiKey: "b"))
        let c = try store.save(id: nil, host: "https://e926.net", username: "carol", secrets: IdentitySecrets(apiKey: "c"))
        let originalB = try store.preferences(for: b.id)
        let huge = String(repeating: "日本語🐾\n", count: 200_000)
        XCTAssertGreaterThan(huge.utf8.count, 2 * 1024 * 1024)
        try store.cache(huge, key: "1", namespace: "posts", for: a.id)
        try store.cache("b", key: "1", namespace: "posts", for: b.id)
        try store.cache("c", key: "1", namespace: "posts", for: c.id)
        try store.apply(AccountProfile(id: 7, name: "alice", avatarID: 9, hasCroppedAvatar: true,
                                       blacklist: huge, pageSize: 100, level: 20, levelName: "Member"), to: a.id)
        XCTAssertEqual(try store.cached(key: "1", namespace: "posts", for: a.id), huge)
        XCTAssertEqual(try store.preferences(for: a.id).blacklist, huge)
        XCTAssertEqual(try store.preferences(for: b.id), originalB)
        store.activate(a.id)
        try store.remove(a)
        XCTAssertNotEqual(store.activeID, a.id)
        XCTAssertNil(try store.cached(key: "1", namespace: "posts", for: a.id))
        XCTAssertEqual(try store.cached(key: "1", namespace: "posts", for: b.id), "b")
        XCTAssertEqual(try store.cached(key: "1", namespace: "posts", for: c.id), "c")
        XCTAssertNil(try store.secrets(for: a.id).apiKey)
    }

    func testKeychainFailureDoesNotSaveIdentityAndLastRemovalCreatesCleanGuest() throws {
        let vault = MemoryVault()
        let store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: vault, defaults: defaults())
        let guest = try XCTUnwrap(store.active)
        vault.failWrites = true
        XCTAssertThrowsError(try store.save(id: nil, host: "e621.net", username: "reader", secrets: IdentitySecrets(apiKey: "key")))
        XCTAssertEqual(store.identities, [guest])
        vault.failWrites = false
        try store.remove(guest)
        XCTAssertEqual(store.identities.count, 1)
        XCTAssertNotEqual(store.activeID, guest.id)
        XCTAssertEqual(store.active?.host, "https://e926.net")
    }

    func testHostCannotChangeAndCustomHeadersCannotOverrideSessionHeaders() throws {
        let store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: MemoryVault(), defaults: defaults())
        let guest = try XCTUnwrap(store.active)
        XCTAssertThrowsError(try store.save(id: guest.id, host: "e621.net", username: nil, secrets: IdentitySecrets()))
        for host in ["https://reader:key@example.com", "https://example.com?q=1"] {
            XCTAssertThrowsError(try IdentityStore.normalizedHost(host))
        }
        XCTAssertEqual(try IdentityStore.normalizedHost(" E926.NET/ "), "https://e926.net")
        XCTAssertEqual(try IdentityStore.normalizedHost("http://custom.test/booru/"), "http://custom.test/booru")
        for headers in [["Host": "other"], ["Connection": "close"], ["X-A": "a\r\nb"], ["Bad Name": "x"]] {
            XCTAssertThrowsError(try IdentityStore.validateHeaders(headers))
        }
        XCTAssertThrowsError(try IdentityEditor.parseHeaders("X-A: a\nx-a: b"))
        XCTAssertEqual(try IdentityEditor.parseHeaders("X-Token: a:b"), ["X-Token": "a:b"])
    }

    func testPendingLinkWaitsForOnboardingUnlockAndMatchingIdentity() throws {
        let defaults = defaults()
        let nav = AppNavigation(defaults: defaults)
        let link = try XCTUnwrap(URL(string: "https://e621.net/posts/42"))
        nav.receive(link)
        let wrongHost = Identity(id: UUID(), host: "https://e926.net", username: nil)
        let correct = Identity(id: UUID(), host: "https://e621.net", username: "reader")
        nav.consume(onboardingComplete: false, identity: correct)
        XCTAssertNotNil(nav.pending)
        nav.isUnlocked = false
        nav.consume(onboardingComplete: true, identity: correct)
        nav.isUnlocked = true
        nav.consume(onboardingComplete: true, identity: wrongHost)
        XCTAssertNotNil(nav.pending)
        let restored = AppNavigation(defaults: defaults)
        restored.consume(onboardingComplete: true, identity: correct)
        XCTAssertNil(restored.pending)
        XCTAssertEqual(restored.browsePath, [.post(42)])
        XCTAssertNil(AppNavigation(defaults: defaults).pending)
    }

    func testCloudflareCookiesExcludeOtherHostsExpiredAndTransientCookies() {
        let good = CloudflareCookie(name: "cf_clearance", value: "one", domain: ".e621.net", path: "/", expires: .now.addingTimeInterval(60), secure: true)
        var expired = good; expired.expires = .distantPast
        var transient = good; transient.name = "cf_chl_seq_1"
        let secrets = IdentitySecrets(cookies: [good, expired, transient])
        XCTAssertEqual(secrets.cookieHeader(host: "e621.net"), "cf_clearance=one")
        var mixed = IdentitySecrets(headers: ["Cookie": "session=keep; cf_clearance=old; cf_chl_seq_1=transient"], cookies: [good])
        mixed.clearCloudflareCookies()
        XCTAssertEqual(mixed.cookieHeader(host: "e621.net"), "session=keep")
        XCTAssertNil(secrets.cookieHeader(host: "e926.net"))
        XCTAssertNil(secrets.cookieHeader(host: "attacker-e621.net"))
    }

    func testStaleChallengeCompletionCannotModifyNewSession() throws {
        let store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: MemoryVault(), defaults: defaults())
        let first = try XCTUnwrap(store.active)
        let second = try store.save(id: nil, host: "e926.net", username: nil, secrets: IdentitySecrets())
        let session = AccountSession(store: store)
        session.activate(first, refreshImmediately: false)
        let oldGeneration = session.generation
        session.activate(second, refreshImmediately: false)
        XCTAssertThrowsError(try session.acceptCookies([], identityID: first.id, generation: oldGeneration))
        XCTAssertEqual(session.identity, second)
        session.api?.close()
    }

    func testSwitchAndRemoveDuringDelayedAccountReadCannotPublishIntoNewIdentity() async throws {
        let store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: MemoryVault(), defaults: defaults())
        let delayed = try store.save(id: nil, host: "http://127.0.0.1:18087", username: "reader",
                                     secrets: IdentitySecrets(apiKey: "test-key", headers: ["X-Fixture-Scenario": "delayed"]))
        let guest = try store.save(id: nil, host: "http://127.0.0.1:18087", username: nil, secrets: IdentitySecrets())
        let session = AccountSession(store: store)
        session.activate(delayed)
        try await Task.sleep(for: .milliseconds(150))
        store.activate(guest.id)
        session.activate(guest)
        try store.remove(delayed)
        try await Task.sleep(for: .milliseconds(2300))
        XCTAssertEqual(session.identity, guest)
        XCTAssertEqual(session.state, .ready)
        XCTAssertNil(session.profile)
        XCTAssertNil(session.avatarURL)
        XCTAssertEqual(session.preferences.blacklist, "")
        XCTAssertEqual(try store.preferences(for: guest.id).blacklist, "")
        session.api?.close()
    }

    func testChallengeBrowsersIsolateSameHostCookiesAndUseEffectiveUserAgent() async throws {
        let identity = Identity(id: UUID(), host: "https://e926.net", username: nil)
        let first = ChallengeBrowser(identity: identity, generation: UUID(), userAgent: "fixture-browser-agent")
        let second = ChallengeBrowser(identity: identity, generation: UUID())
        let cookie = try XCTUnwrap(HTTPCookie(properties: [.name: "cf_clearance", .value: "private-one", .domain: "e926.net", .path: "/", .secure: "TRUE"]))
        await first.webView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
        let firstCookies = await first.cookies()
        let secondCookies = await second.cookies()
        XCTAssertEqual(firstCookies.map(\.value), ["private-one"])
        XCTAssertTrue(secondCookies.isEmpty)
        XCTAssertEqual(first.webView.customUserAgent, "fixture-browser-agent")
        await first.clear()
        let cleared = await first.cookies()
        XCTAssertTrue(cleared.isEmpty)
        await second.clear()
    }

    func testCroppedAvatarKeepsSourceCDNAndUsesAccountAndPostIDs() throws {
        let post = Post(id: 99, previewURL: URL(string: "https://static.example/data/preview/image.jpg"),
                        fileURL: URL(string: "https://static.example/data/image.jpg"), mediaVariants: [])
        let profile = AccountProfile(id: 42, name: "reader", avatarID: 99, hasCroppedAvatar: true,
                                     blacklist: nil, pageSize: nil, level: nil, levelName: nil)
        XCTAssertEqual(AccountSession.avatarURL(post: post, profile: profile)?.absoluteString,
                       "https://static.example/data/avatars/42.jpg?t=99")
    }

    func testInteractiveWebVerificationCapturesClearanceAndRetriesOnlyMatchingSession() async throws {
        let store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: MemoryVault(), defaults: defaults())
        let identity = try store.save(id: nil, host: "http://127.0.0.1:18087", username: nil,
                                      secrets: IdentitySecrets(headers: ["X-Fixture-Scenario": "challenge"]))
        let other = try store.save(id: nil, host: "http://127.0.0.1:18087", username: nil, secrets: IdentitySecrets())
        let session = AccountSession(store: store)
        session.activate(identity)
        for _ in 0..<200 where session.state != .challenge { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(session.state, .challenge)
        let browser = ChallengeBrowser(identity: identity, generation: session.generation, userAgent: session.effectiveUserAgent)
        await browser.load()
        for _ in 0..<200 where browser.webView.isLoading { try await Task.sleep(for: .milliseconds(25)) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            browser.webView.evaluateJavaScript("document.querySelector('a').click()") { _, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        var cookies: [CloudflareCookie] = []
        for _ in 0..<200 {
            cookies = await browser.cookies()
            if !cookies.isEmpty { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(cookies.map(\.name), ["cf_clearance"])
        try session.acceptCookies(cookies, identityID: identity.id, generation: browser.generation)
        for _ in 0..<200 where session.state != .ready { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(session.state, .ready)
        XCTAssertEqual(try store.secrets(for: identity.id).cookies.count, 1)
        XCTAssertTrue(try store.secrets(for: other.id).cookies.isEmpty)
        await browser.clear(); session.api?.close()
    }

    func testMissingBlacklistPreferencesFailClosedBeforeCreatingMediaOrAPI() throws {
        let container = try NativeSchema.container(inMemory: true)
        let store = try IdentityStore(container: container, vault: MemoryVault(), defaults: defaults())
        let guest = try XCTUnwrap(store.active)
        let context = ModelContext(container)
        for row in try context.fetch(FetchDescriptor<AccountPreferencesRecord>()) { context.delete(row) }
        try context.save()
        let session = AccountSession(store: store)
        session.activate(guest)
        XCTAssertEqual(session.state, .failed(.storage))
        XCTAssertNil(session.api); XCTAssertNil(session.mediaCache)
    }

    func testKeychainRoundTripAndPerIdentityDeletion() throws {
        let vault = KeychainVault(service: "e1547.tests.\(UUID().uuidString)")
        let a = UUID(), b = UUID()
        defer { try? vault.remove(a); try? vault.remove(b) }
        try vault.write(IdentitySecrets(apiKey: "first", headers: ["X-Test": "private"]), for: a)
        try vault.write(IdentitySecrets(apiKey: "second"), for: b)
        XCTAssertEqual(try vault.read(a)?.headers, ["X-Test": "private"])
        try vault.write(IdentitySecrets(apiKey: "updated"), for: a)
        XCTAssertEqual(try vault.read(a)?.apiKey, "updated")
        try vault.remove(a)
        XCTAssertNil(try vault.read(a))
        XCTAssertEqual(try vault.read(b)?.apiKey, "second")
    }
}

@MainActor private final class MemoryVault: SecretStorage {
    var items: [UUID: IdentitySecrets] = [:]
    var failWrites = false
    func read(_ identityID: UUID) throws -> IdentitySecrets? { items[identityID] }
    func write(_ secrets: IdentitySecrets, for identityID: UUID) throws {
        if failWrites { throw KeychainFailure(status: -1) }
        items[identityID] = secrets
    }
    func remove(_ identityID: UUID) throws { items[identityID] = nil }
}
