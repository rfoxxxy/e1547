#if DEBUG
import Foundation
import SwiftData
import UserNotifications

/// Explicit, local-only UI-test launch. Never opens the normal store or Keychain.
@MainActor final class DebugUIFixture {
    static let launchArgument = "--e1547-ui-fixture"
    static let sessionArgument = "--e1547-ui-session"
    static let baseURL = "http://127.0.0.1:18087"
    static let active: DebugUIFixture? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains(launchArgument) else { return nil }
        guard let index = arguments.firstIndex(of: sessionArgument),
              arguments.indices.contains(index + 1),
              let id = UUID(uuidString: arguments[index + 1]) else {
            // Fail closed: invalid test configuration must not fall back to user data.
            preconditionFailure("UI fixture launch requires a UUID session argument")
        }
        return DebugUIFixture(id: id)
    }()

    let identityID: UUID
    let sessionName: String
    let defaults: UserDefaults
    let gallery: Bool
    let queue: Bool
    let directory: URL
    let pinStorage: MemoryPINStorage
    private let onboarding: Bool
    private let persistent: Bool
    private lazy var vault = FixtureVault(directory: persistent ? directory : nil)

    private init(id: UUID) {
        identityID = id
        onboarding = ProcessInfo.processInfo.arguments.contains("--e1547-ui-onboarding")
        persistent = onboarding || ProcessInfo.processInfo.arguments.contains("--e1547-ui-persistent")
        if ProcessInfo.processInfo.arguments.contains("--e1547-ui-lock") {
            guard let pin = try? PINCredential.create("1234") else { preconditionFailure("Could not create isolated lock fixture") }
            pinStorage = MemoryPINStorage(value: pin)
        } else { pinStorage = MemoryPINStorage() }
        gallery = ProcessInfo.processInfo.arguments.contains("--e1547-ui-gallery")
        queue = ProcessInfo.processInfo.arguments.contains("--e1547-ui-queue")
        sessionName = "xcui-" + id.uuidString.lowercased()
        directory = URL.temporaryDirectory.appending(path: "UIFixtures", directoryHint: .isDirectory)
            .appending(path: sessionName, directoryHint: .isDirectory)
        guard let defaults = UserDefaults(suiteName: "me.alexsyw.e1547.ui-fixture." + sessionName) else {
            preconditionFailure("Could not create isolated UI fixture defaults")
        }
        self.defaults = defaults
        // Relaunch acceptance reuses only this UUID's isolated store and defaults.
        // Ordinary fixtures retain their existing reset-on-launch behavior.
        guard !persistent || !defaults.bool(forKey: "fixture.initialized") else { return }
        defaults.set(false, forKey: "privacy.biometric")
        defaults.set(false, forKey: "privacy.hideSwitcher")
        defaults.set(!onboarding, forKey: "onboarding.complete")
        defaults.set("light", forKey: "appearance.theme")
        defaults.set(gallery ? "comic" : "grid", forKey: "posts.layout")
        defaults.set(140.0, forKey: "posts.tileWidth")
        defaults.set(true, forKey: "posts.showInfo")
        defaults.set(true, forKey: "media.muted")
        defaults.set(id.uuidString, forKey: "identity.active")
        defaults.set(true, forKey: "fixture.initialized")
    }

    func makeStore() throws -> IdentityStore {
        let container: ModelContainer
        if persistent {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let schema = Schema(versionedSchema: NativeSchemaV8.self)
            container = try ModelContainer(for: schema, migrationPlan: NativeMigrationPlan.self,
                configurations: ModelConfiguration(schema: schema, url: directory.appending(path: "fixture.store")))
        } else { container = try NativeSchema.container(inMemory: true) }
        let context = ModelContext(container)
        // Seed before IdentityStore.init so it never creates the ordinary e926 guest.
        if try context.fetchCount(FetchDescriptor<IdentityRecord>()) == 0 {
            context.insert(IdentityRecord(id: identityID, host: Self.baseURL, username: onboarding ? nil : "reader"))
            let preferences = AccountPreferencesRecord(identityID: identityID, host: Self.baseURL)
            preferences.homeQuery = gallery || queue ? "" : "id:1000"
            context.insert(preferences)
            try context.save()
            try vault.write(IdentitySecrets(apiKey: onboarding ? nil : "test-key", headers: [
                "X-Fixture-Session": sessionName,
                "X-Fixture-Data": "workflow",
                "X-Fixture-Scenario": queue ? "normal" : "challenge-write",
            ]), for: identityID)
        }
        return try IdentityStore(container: container, vault: vault, defaults: defaults,
                                 taskFiles: TaskFileStorage(root: directory.appending(path: "QueuedOriginals", directoryHint: .isDirectory)))
    }

    private final class FixtureVault: SecretStorage {
        private var values: [UUID: IdentitySecrets] = [:]
        private let directory: URL?
        init(directory: URL?) { self.directory = directory?.appending(path: "SyntheticSecrets", directoryHint: .isDirectory) }
        func read(_ identityID: UUID) throws -> IdentitySecrets? {
            guard let directory else { return values[identityID] }
            let file = directory.appending(path: identityID.uuidString + ".json")
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            return try JSONDecoder().decode(IdentitySecrets.self, from: Data(contentsOf: file))
        }
        func write(_ secrets: IdentitySecrets, for identityID: UUID) throws {
            guard let directory else { values[identityID] = secrets; return }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(secrets).write(to: directory.appending(path: identityID.uuidString + ".json"), options: .atomic)
        }
        func remove(_ identityID: UUID) throws {
            guard let directory else { values.removeValue(forKey: identityID); return }
            let file = directory.appending(path: identityID.uuidString + ".json")
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
    }
}

/// P5 reconciliation must not inspect or remove the user's OS notifications.
@MainActor final class UIUnavailableNotifications: FollowNotificationBackend {
    func requestPermission() async {}
    func authorization() async -> Int { UNAuthorizationStatus.denied.rawValue }
    func identifiers() async -> [String] { [] }
    func remove(_ identifiers: [String]) {}
    func add(_ delivery: FollowNotificationDelivery) async throws {}
}
#endif
