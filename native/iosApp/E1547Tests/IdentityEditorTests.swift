import XCTest
@testable import E1547

@MainActor final class IdentityEditorTests: XCTestCase {
    func testGuestHeaderReadFailureBlocksSaveUntilExplicitRetryLoadsOriginalSecrets() throws {
        let suite = "identity.editor.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = EditorReadFailureVault()
        let store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: vault, defaults: defaults)
        let cookie = CloudflareCookie(name: "cf_clearance", value: "keep-cookie", domain: "custom.example", path: "/", expires: nil, secure: true)
        let original = IdentitySecrets(headers: ["X-Token": "keep-this-value", "X-Account": "guest", "Cookie": "session=keep; cf_clearance=keep-header-clearance"], cookies: [cookie])
        let guest = try store.save(id: nil, host: "https://custom.example", username: nil, secrets: original)
        let writesBeforeEdit = vault.writeCount
        var editor = IdentityEditorCredentials()
        vault.failNextRead = true

        XCTAssertThrowsError(try editor.load(store: store, identityID: guest.id))
        XCTAssertFalse(editor.isLoaded)
        XCTAssertTrue(editor.loadFailed)
        XCTAssertFalse(vault.failNextRead, "The next vault read would now succeed, as in the reported failure")
        let readsAfterFailure = vault.readCount
        XCTAssertThrowsError(try store.save(id: guest.id, host: guest.host, username: nil,
            secrets: editor.updatedSecrets(authenticated: false, username: "", apiKey: "", originalUsername: guest.username))) {
            XCTAssertEqual($0 as? NativeAPIError, .storage)
        }
        XCTAssertEqual(vault.readCount, readsAfterFailure, "Save must stop before touching the vault again")
        XCTAssertEqual(vault.writeCount, writesBeforeEdit)
        XCTAssertEqual(vault.items[guest.id], original)

        try editor.load(store: store, identityID: guest.id)
        XCTAssertTrue(editor.isLoaded)
        XCTAssertFalse(editor.loadFailed)
        XCTAssertEqual(try IdentityEditor.parseHeaders(editor.headers), original.headers)
        let saved = try store.save(id: guest.id, host: guest.host, username: nil,
            secrets: editor.updatedSecrets(authenticated: false, username: "", apiKey: "", originalUsername: guest.username))
        XCTAssertEqual(saved, guest)
        XCTAssertEqual(vault.items[guest.id], original)
        XCTAssertEqual(vault.writeCount, writesBeforeEdit + 1)

        editor.headers += "\nX-Extra: edited"
        let edited = try editor.updatedSecrets(authenticated: false, username: "", apiKey: "", originalUsername: guest.username)
        _ = try store.save(id: guest.id, host: guest.host, username: nil, secrets: edited)
        XCTAssertEqual(vault.items[guest.id]?.headers["Cookie"], original.headers["Cookie"])
        XCTAssertEqual(vault.items[guest.id]?.cookies, original.cookies)
        XCTAssertEqual(vault.items[guest.id]?.headers["X-Extra"], "edited")
    }

    func testRetryKeepsStoredAPIKeyAndSuccessfulReloadDoesNotReplaceHeaderDraft() throws {
        let suite = "identity.editor.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = EditorReadFailureVault()
        let store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: vault, defaults: defaults)
        let cookie = CloudflareCookie(name: "cf_clearance", value: "keep-cookie", domain: "custom.example", path: "/", expires: nil, secure: true)
        let original = IdentitySecrets(apiKey: "stored-api-key", headers: ["X-Token": "original"], cookies: [cookie])
        let identity = try store.save(id: nil, host: "https://custom.example", username: "reader", secrets: original)
        var editor = IdentityEditorCredentials()
        vault.failNextRead = true
        XCTAssertThrowsError(try editor.load(store: store, identityID: identity.id))
        try editor.load(store: store, identityID: identity.id)
        XCTAssertEqual(try editor.updatedSecrets(authenticated: true, username: "reader", apiKey: "", originalUsername: identity.username), original)
        XCTAssertEqual(try editor.updatedSecrets(authenticated: true, username: " reader \n", apiKey: "stored-api-key", originalUsername: identity.username), original,
                       "Reentering the same effective username/key must keep clearance")

        editor.headers = "X-Token: edited"
        let readsAfterLoad = vault.readCount
        try editor.load(store: store, identityID: identity.id)
        XCTAssertEqual(vault.readCount, readsAfterLoad)
        XCTAssertEqual(editor.headers, "X-Token: edited")
        let updated = try editor.updatedSecrets(authenticated: true, username: "reader", apiKey: "", originalUsername: identity.username)
        _ = try store.save(id: identity.id, host: identity.host, username: identity.username, secrets: updated)
        XCTAssertEqual(vault.items[identity.id]?.headers, ["X-Token": "edited"])
        XCTAssertEqual(vault.items[identity.id]?.apiKey, original.apiKey)
        XCTAssertEqual(vault.items[identity.id]?.cookies, original.cookies)
    }

    func testSignOutAndEffectiveCredentialChangesInvalidateClearanceButKeepOtherCookies() throws {
        let suite = "identity.editor.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = EditorReadFailureVault()
        let store = try IdentityStore(container: NativeSchema.container(inMemory: true), vault: vault, defaults: defaults)
        let cookie = CloudflareCookie(name: "cf_clearance", value: "old-clearance", domain: "custom.example", path: "/", expires: nil, secure: true)
        let original = IdentitySecrets(apiKey: "old-key", headers: ["X-Token": "keep-header", "Cookie": "session=keep; cf_clearance=old-header-clearance; cf_chl_seq_1=transient"], cookies: [cookie])
        let identity = try store.save(id: nil, host: "https://custom.example", username: "reader", secrets: original)
        var editor = IdentityEditorCredentials()
        try editor.load(store: store, identityID: identity.id)

        let changedUser = try editor.updatedSecrets(authenticated: true, username: "other-reader", apiKey: "", originalUsername: identity.username)
        let changedKey = try editor.updatedSecrets(authenticated: true, username: "reader", apiKey: "new-key", originalUsername: identity.username)
        let signedOut = try editor.updatedSecrets(authenticated: false, username: "reader", apiKey: "", originalUsername: identity.username)
        for changed in [changedUser, changedKey, signedOut] {
            XCTAssertTrue(changed.cookies.isEmpty)
            XCTAssertEqual(changed.headers["Cookie"], "session=keep")
            XCTAssertEqual(changed.headers["X-Token"], "keep-header")
        }
        XCTAssertEqual(changedUser.apiKey, "old-key")
        XCTAssertEqual(changedKey.apiKey, "new-key")
        XCTAssertNil(signedOut.apiKey)
        let guest = try store.save(id: identity.id, host: identity.host, username: nil, secrets: signedOut)
        XCTAssertNil(guest.username)
        XCTAssertEqual(vault.items[identity.id], signedOut)
    }
}

@MainActor private final class EditorReadFailureVault: SecretStorage {
    var items: [UUID: IdentitySecrets] = [:]
    var failNextRead = false
    private(set) var readCount = 0
    private(set) var writeCount = 0

    func read(_ identityID: UUID) throws -> IdentitySecrets? {
        readCount += 1
        if failNextRead {
            failNextRead = false
            throw KeychainFailure(status: -1)
        }
        return items[identityID]
    }

    func write(_ secrets: IdentitySecrets, for identityID: UUID) throws {
        writeCount += 1
        items[identityID] = secrets
    }

    func remove(_ identityID: UUID) throws { items[identityID] = nil }
}
