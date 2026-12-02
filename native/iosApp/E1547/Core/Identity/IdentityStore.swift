import Foundation
import Observation
import SwiftData

@Model final class IdentityRecord {
    @Attribute(.unique) var id: UUID
    var host: String
    var username: String?
    var createdAt: Date
    init(id: UUID, host: String, username: String?) {
        self.id = id; self.host = host; self.username = username; createdAt = .now
    }
}

@Model final class AccountPreferencesRecord {
    @Attribute(.unique) var identityID: UUID
    var pageSize: Int
    var blacklist: String
    var profileID: Int64?
    var avatarID: Int64?
    var hasCroppedAvatar: Bool
    var homeQuery: String = ""
    init(identityID: UUID, host: String = "") {
        self.identityID = identityID; pageSize = 75; blacklist = IdentityDefaults.blacklist(for: host); hasCroppedAvatar = false
        homeQuery = IdentityDefaults.homeQuery(for: host)
    }
}

/// Payloads are fetched individually. Identity and navigation lists never hydrate them.
@Model final class AccountCacheRecord {
    @Attribute(.unique) var key: String
    var identityID: UUID
    var namespace: String
    var payload: String
    var updatedAt: Date
    init(identityID: UUID, namespace: String, key: String, payload: String) {
        self.key = "\(identityID.uuidString)/\(namespace)/\(key)"
        self.identityID = identityID; self.namespace = namespace; self.payload = payload; updatedAt = .now
    }
}

enum NativeSchema: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(1, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [IdentityRecord.self, AccountPreferencesRecord.self, AccountCacheRecord.self]
    }
    static func container(inMemory: Bool = false) throws -> ModelContainer {
        if !inMemory { try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true) }
        let schema = Schema(versionedSchema: NativeSchemaV8.self)
        return try ModelContainer(for: schema, migrationPlan: NativeMigrationPlan.self, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory))
    }
}

struct Identity: Identifiable, Sendable, Equatable {
    let id: UUID
    let host: String
    let username: String?
    var displayName: String { username ?? String(localized: "identity.guest") }
}

struct AccountPreferences: Sendable, Equatable {
    var pageSize = 75
    var blacklist = ""
    var profileID: Int64?
    var avatarID: Int64?
    var hasCroppedAvatar = false
    var homeQuery = ""
}

enum IdentityError: Error { case invalidHost, invalidCredentials, invalidHeaders, missingIdentity }

@MainActor @Observable final class IdentityStore {
    @ObservationIgnored lazy var activity = NativeActivity(store: self)
    @ObservationIgnored lazy var tasks = NativeTaskQueue(store: self)
    @ObservationIgnored var diagnostics: NativeDiagnostics?
    @ObservationIgnored var preferenceWriteFailed: (() -> Void)?
    let taskFileStorage: TaskFileStorage
    private let container: ModelContainer
    var persistence: ModelContainer { container }
    var preferenceStorage: UserDefaults { defaults }
    private var networkRevisions: [UUID: UUID] = [:]
    private let vault: any SecretStorage
    private let defaults: UserDefaults
    private(set) var identities: [Identity] = []
    private(set) var restoreRevision = UUID()
    private(set) var activeID: UUID?
    var active: Identity? { identities.first { $0.id == activeID } }

    init(container: ModelContainer, vault: any SecretStorage = KeychainVault(), defaults: UserDefaults = .standard, taskFiles: TaskFileStorage? = nil) throws {
        self.container = container; self.vault = vault; self.defaults = defaults
        if let taskFiles { taskFileStorage = taskFiles }
        else if container.configurations.allSatisfy(\.isStoredInMemoryOnly) {
            taskFileStorage = TaskFileStorage(root: URL.temporaryDirectory.appending(path: "IsolatedTaskFiles/" + UUID().uuidString, directoryHint: .isDirectory))
        } else { taskFileStorage = TaskFileStorage() }
        try PortablePreferences.applyPending(in: container, defaults: defaults)
        try reload()
        activeID = defaults.string(forKey: "identity.active").flatMap(UUID.init(uuidString:))
        if identities.isEmpty { _ = try save(id: nil, host: "https://e926.net", username: nil, secrets: IdentitySecrets()) }
        if active == nil, let first = identities.first { activate(first.id) }
    }

    func recordDiagnostic(_ level: NativeDiagnosticLevel = .info, source: String, event: String, attributes: [String: NativeDiagnosticValue] = [:]) {
        guard let diagnostics else { return }
        Task { await diagnostics.record(level, source: source, event: event, attributes: attributes) }
    }

    @discardableResult func activate(_ id: UUID) -> Bool {
        guard identities.contains(where: { $0.id == id }) else { return false }
        do {
            let context = ModelContext(container)
            if let row = try context.fetch(FetchDescriptor<PreferenceImportRecord>()).first, row.activeIdentityID != id {
                row.activeIdentityID = id; try context.save()
            }
        } catch { preferenceWriteFailed?(); return false }
        activeID = id; defaults.set(id.uuidString, forKey: "identity.active"); return true
    }
    func writePreference(_ value: PortablePreferenceValue, key: String) throws {
        let context = ModelContext(container)
        let row = try context.fetch(FetchDescriptor<PreferenceImportRecord>()).first
        var preferences = try row.map { try JSONDecoder().decode(PortablePreferences.self, from: $0.payload) } ?? PortablePreferences(defaults: defaults)
        try preferences.set(value, for: key)
        let payload = try JSONEncoder().encode(preferences)
        if let row { row.payload = payload; row.activeIdentityID = activeID }
        else { context.insert(PreferenceImportRecord(payload: payload, activeIdentityID: activeID)) }
        try context.save()
        value.apply(key: key, defaults: defaults)
    }

    @discardableResult
    func save(id: UUID?, host: String, username: String?, secrets: IdentitySecrets) throws -> Identity {
        let host = try Self.normalizedHost(host)
        let username = username?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        guard username == nil || (!(secrets.apiKey ?? "").isEmpty && username?.contains(":") == false) else { throw IdentityError.invalidCredentials }
        try Self.validateHeaders(secrets.headers)
        let context = ModelContext(container)
        let identityID = id ?? UUID()
        let previous = try vault.read(identityID)
        let record: IdentityRecord
        if id != nil {
            guard let existing = try context.fetch(FetchDescriptor<IdentityRecord>(predicate: #Predicate { $0.id == identityID })).first,
                  existing.host == host else { throw IdentityError.missingIdentity }
            record = existing
        } else {
            record = IdentityRecord(id: identityID, host: host, username: username)
            context.insert(record)
            context.insert(AccountPreferencesRecord(identityID: identityID, host: host))
        }
        record.username = username
        var sanitized = secrets
        if username == nil { sanitized.apiKey = nil }
        // A Keychain failure must never leave a seemingly valid identity in the DB.
        try vault.write(sanitized, for: identityID)
        do { try context.save() }
        catch {
            if let previous { try? vault.write(previous, for: identityID) }
            else { try? vault.remove(identityID) }
            throw error
        }
        try reload()
        networkRevisions[identityID] = UUID()
        return Identity(id: identityID, host: host, username: username)
    }

    func remove(_ identity: Identity) throws {
        // Ensure a guest always remains, without reusing the deleted account's state.
        if identities.count == 1 { _ = try save(id: nil, host: "https://e926.net", username: nil, secrets: IdentitySecrets()) }
        let id = identity.id
        let context = ModelContext(container)
        for row in try context.fetch(FetchDescriptor<IdentityRecord>(predicate: #Predicate { $0.id == id })) { context.delete(row) }
        for row in try context.fetch(FetchDescriptor<AccountPreferencesRecord>(predicate: #Predicate { $0.identityID == id })) { context.delete(row) }
        for row in try context.fetch(FetchDescriptor<AccountCacheRecord>(predicate: #Predicate { $0.identityID == id })) { context.delete(row) }
        for row in try context.fetch(FetchDescriptor<SavedExpressionRecord>(predicate: #Predicate { $0.identityID == id })) { context.delete(row) }
        for row in try context.fetch(FetchDescriptor<HistoryRecord>(predicate: #Predicate { $0.identityID == id })) { context.delete(row) }
        for row in try context.fetch(FetchDescriptor<HistoryPreferencesRecord>(predicate: #Predicate { $0.identityID == id })) { context.delete(row) }
        for row in try context.fetch(FetchDescriptor<BlacklistOwnershipRecord>(predicate: #Predicate { $0.identityID == id })) { context.delete(row) }
        for row in try context.fetch(FetchDescriptor<FollowThumbnailRecord>(predicate: #Predicate { $0.identityID == id })) { context.delete(row) }
        for row in try context.fetch(FetchDescriptor<FollowNotificationOutboxRecord>(predicate: #Predicate { $0.identityID == id })) { context.delete(row) }
        for row in try context.fetch(FetchDescriptor<RestoredPermissionRecord>(predicate: #Predicate { $0.identityID == id })) { context.delete(row) }
        for row in try context.fetch(FetchDescriptor<PageSizeOverrideRecord>(predicate: #Predicate { $0.identityID == id })) { context.delete(row) }
        for row in try context.fetch(FetchDescriptor<NativeTaskRecord>(predicate: #Predicate { $0.identityID == id })) { context.delete(row) }
        let nextActive = activeID == id ? identities.first(where: { $0.id != id })?.id : activeID
        if let projection = try context.fetch(FetchDescriptor<PreferenceImportRecord>()).first { projection.activeIdentityID = nextActive }
        let previous = try vault.read(id)
        try vault.remove(id)
        do { try context.save() }
        catch { if let previous { try? vault.write(previous, for: id) }; throw error }
        try reload()
        tasks.identityRemoved(id)
        if let nextActive { activeID = nextActive; defaults.set(nextActive.uuidString, forKey: "identity.active") }
    }

    func networkRevision(for id: UUID) -> UUID {
        if let value = networkRevisions[id] { return value }
        let value = UUID(); networkRevisions[id] = value; return value
    }
    func secrets(for id: UUID) throws -> IdentitySecrets { try vault.read(id) ?? IdentitySecrets() }
    func updateSecrets(_ secrets: IdentitySecrets, for id: UUID) throws {
        guard identities.contains(where: { $0.id == id }) else { throw IdentityError.missingIdentity }
        try vault.write(secrets, for: id)
        networkRevisions[id] = UUID()
    }

    func preferences(for id: UUID) throws -> AccountPreferences {
        let context = ModelContext(container)
        guard let record = try context.fetch(FetchDescriptor<AccountPreferencesRecord>(predicate: #Predicate { $0.identityID == id })).first
        else { throw IdentityError.missingIdentity }
        let pageSize = try context.fetch(FetchDescriptor<PageSizeOverrideRecord>(predicate: #Predicate { $0.identityID == id })).first?.pageSize ?? record.pageSize
        return AccountPreferences(pageSize: pageSize, blacklist: record.blacklist, profileID: record.profileID,
                                  avatarID: record.avatarID, hasCroppedAvatar: record.hasCroppedAvatar, homeQuery: record.homeQuery)
    }

    func saveBrowsingPreferences(homeQuery: String, pageSizeOverride: Int?, for id: UUID) throws {
        guard identities.contains(where: { $0.id == id }), pageSizeOverride.map({ (1...320).contains($0) }) ?? true else { throw NativeAPIError.validation }
        let context = ModelContext(container)
        guard let preferences = try context.fetch(FetchDescriptor<AccountPreferencesRecord>(predicate: #Predicate { $0.identityID == id })).first else { throw IdentityError.missingIdentity }
        let override = try context.fetch(FetchDescriptor<PageSizeOverrideRecord>(predicate: #Predicate { $0.identityID == id })).first
        preferences.homeQuery = homeQuery
        if let pageSizeOverride {
            if let override { override.pageSize = pageSizeOverride }
            else { context.insert(PageSizeOverrideRecord(identityID: id, pageSize: pageSizeOverride)) }
        } else if let override { context.delete(override) }
        try context.save()
    }
    func setPageSize(_ value: Int?, for id: UUID) throws {
        guard identities.contains(where: { $0.id == id }), value.map({ (1...320).contains($0) }) ?? true else { throw NativeAPIError.validation }
        let context = ModelContext(container)
        let row = try context.fetch(FetchDescriptor<PageSizeOverrideRecord>(predicate: #Predicate { $0.identityID == id })).first
        if let value {
            if let row { row.pageSize = value }
            else { context.insert(PageSizeOverrideRecord(identityID: id, pageSize: value)) }
        } else if let row { context.delete(row) }
        try context.save()
    }
    func requiresNotificationConsent(for id: UUID) throws -> Bool {
        try ModelContext(container).fetch(FetchDescriptor<RestoredPermissionRecord>(predicate: #Predicate { $0.identityID == id })).first?.notifications == true
    }
    func acceptNotificationConsent(for id: UUID) throws {
        let context = ModelContext(container)
        for row in try context.fetch(FetchDescriptor<RestoredPermissionRecord>(predicate: #Predicate { $0.identityID == id })) { context.delete(row) }
        try context.save(); activity.changed()
    }
    func pageSizeOverride(for id: UUID) throws -> Int? {
        try ModelContext(container).fetch(FetchDescriptor<PageSizeOverrideRecord>(predicate: #Predicate { $0.identityID == id })).first?.pageSize
    }

    func saveHomeQuery(_ query: String, for id: UUID) throws {
        let context = ModelContext(container)
        guard let record = try context.fetch(FetchDescriptor<AccountPreferencesRecord>(predicate: #Predicate { $0.identityID == id })).first
        else { throw IdentityError.missingIdentity }
        record.homeQuery = query
        try context.save()
    }

    func blacklistIsLocal(for id: UUID) throws -> Bool {
        let context = ModelContext(container)
        return try context.fetch(FetchDescriptor<BlacklistOwnershipRecord>(predicate: #Predicate { $0.identityID == id })).first?.localOverride ?? false
    }
    func saveBlacklist(_ value: String, for id: UUID, localOverride: Bool = true) throws {
        let context = ModelContext(container)
        guard let record = try context.fetch(FetchDescriptor<AccountPreferencesRecord>(predicate: #Predicate { $0.identityID == id })).first
        else { throw IdentityError.missingIdentity }
        record.blacklist = value
        let ownership = try context.fetch(FetchDescriptor<BlacklistOwnershipRecord>(predicate: #Predicate { $0.identityID == id })).first ?? BlacklistOwnershipRecord(identityID: id, localOverride: localOverride)
        ownership.localOverride = localOverride; context.insert(ownership)
        try context.save()
    }
    func savedExpressions(for id: UUID) throws -> [SavedExpression] {
        let context = ModelContext(container)
        let thumbnails = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<FollowThumbnailRecord>(predicate: #Predicate { $0.identityID == id })).map { ($0.followID, $0) })
        return try context.fetch(FetchDescriptor<SavedExpressionRecord>(predicate: #Predicate { $0.identityID == id }, sortBy: [SortDescriptor(\.createdAt)]))
            .map { record in SavedExpression(id: record.id, identityID: record.identityID, expression: record.expression, title: record.title, alias: record.alias,
                                   kind: SavedExpression.Kind(rawValue: record.kind) ?? .update, latestPostID: record.latestPostID,
                                   unseenCount: record.unseenCount, thumbnail: record.thumbnail, updatedAt: record.updatedAt,
                                   thumbnailPostID: thumbnails[record.id].flatMap { thumbnail in thumbnail.url == (record.thumbnail ?? "") ? thumbnail.postID : nil }) }
    }
    func setSavedExpression(_ expression: String, kind: SavedExpression.Kind?, for id: UUID) throws {
        guard identities.contains(where: { $0.id == id }) else { throw IdentityError.missingIdentity }
        let expression = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expression.isEmpty else { return }
        let context = ModelContext(container)
        let records = try context.fetch(FetchDescriptor<SavedExpressionRecord>(predicate: #Predicate { $0.identityID == id }))
        let record = SavedExpression.lookup(expression, in: records, text: \.expression)
        if let kind {
            if let record {
                record.kind = kind.rawValue
                if kind != .notify { try FollowNotificationOutbox.remove(followID: record.id, identityID: id, in: context) }
            }
            else { context.insert(SavedExpressionRecord(identityID: id, expression: expression, kind: kind)) }
        } else if let record {
            try FollowThumbnailStorage.remove(followID: record.id, in: context)
            try FollowNotificationOutbox.remove(followID: record.id, identityID: id, in: context)
            context.delete(record)
        }
        try context.save()
    }

    func apply(_ profile: AccountProfile, to id: UUID, replaceBlacklist: Bool = false) throws {
        let context = ModelContext(container)
        guard let record = try context.fetch(FetchDescriptor<AccountPreferencesRecord>(predicate: #Predicate { $0.identityID == id })).first
        else { throw IdentityError.missingIdentity }
        if let pageSize = profile.pageSize { record.pageSize = pageSize }
        let ownership = try context.fetch(FetchDescriptor<BlacklistOwnershipRecord>(predicate: #Predicate { $0.identityID == id })).first
        if let blacklist = profile.blacklist, replaceBlacklist || ownership?.localOverride != true {
            record.blacklist = blacklist
            if replaceBlacklist { ownership?.localOverride = false }
        }
        record.profileID = profile.id; record.avatarID = profile.avatarID; record.hasCroppedAvatar = profile.hasCroppedAvatar
        try context.save()
    }

    func cache(_ payload: String, key: String, namespace: String, for id: UUID) throws {
        guard identities.contains(where: { $0.id == id }) else { throw IdentityError.missingIdentity }
        let context = ModelContext(container)
        let compound = "\(id.uuidString)/\(namespace)/\(key)"
        if let existing = try context.fetch(FetchDescriptor<AccountCacheRecord>(predicate: #Predicate { $0.key == compound })).first {
            existing.payload = payload; existing.updatedAt = .now
        } else { context.insert(AccountCacheRecord(identityID: id, namespace: namespace, key: key, payload: payload)) }
        try context.save()
    }

    func cached(key: String, namespace: String, for id: UUID) throws -> String? {
        let compound = "\(id.uuidString)/\(namespace)/\(key)"
        return try ModelContext(container).fetch(FetchDescriptor<AccountCacheRecord>(predicate: #Predicate { $0.key == compound })).first?.payload
    }

    func replaceLocalData(with backup: NativeBackup) throws {
        try backup.validate()
        let old = identities.map(\.id)
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let replacement = try NativeBackupService.replaceRecords(backup, in: context)
        try context.save()
        // The transaction has committed. Publish the already-validated value
        // projection; a new database read cannot misclassify success as rollback.
        identities = replacement.identities; networkRevisions = [:]
        activeID = replacement.activeIdentityID
        defaults.set(replacement.activeIdentityID.uuidString, forKey: "identity.active")
        // Every imported identity has a new UUID: no previous Keychain entry can
        // authorize it, even if optional cleanup fails after the database commit.
        for id in old {
            do { try vault.remove(id) }
            catch { recordDiagnostic(.warning, source: "backup", event: "backup.oldCredentials.cleanupFailed") }
        }
        backup.preferences.apply(to: defaults)
        defaults.removeObject(forKey: "navigation.pendingLink")
        defaults.removeObject(forKey: "navigation.pendingNotification")
        restoreRevision = UUID()
        activity.changed()
    }

    private func reload() throws {
        identities = try ModelContext(container).fetch(FetchDescriptor<IdentityRecord>(sortBy: [SortDescriptor(\.createdAt)]))
            .map { Identity(id: $0.id, host: $0.host, username: $0.username) }
    }

    static func normalizedHost(_ raw: String) throws -> String {
        let raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var url = URLComponents(string: raw.contains("://") ? raw : "https://\(raw)"),
              ["https", "http"].contains(url.scheme ?? ""), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { throw IdentityError.invalidHost }
        url.host = host.lowercased()
        while url.path.hasSuffix("/") { url.path.removeLast() }
        guard let normalized = url.string else { throw IdentityError.invalidHost }
        return normalized
    }

    static func validateHeaders(_ headers: [String: String]) throws {
        let reserved = ["host", "content-length", "connection", "transfer-encoding"]
        var names = Set<String>()
        for (name, value) in headers {
            guard !reserved.contains(name.lowercased()), !name.isEmpty,
                  name.utf8.allSatisfy({ (33...126).contains($0) && !"()<>@,;:\\\"/[]?={} \t".utf8.contains($0) }),
                  !value.utf8.contains(13), !value.utf8.contains(10), names.insert(name.lowercased()).inserted
            else { throw IdentityError.invalidHeaders }
        }
    }
}

extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }

enum IdentityDefaults {
    static func isCanonicalSite(_ host: String) -> Bool { ["https://e621.net", "https://e926.net"].contains(host) }
    static func blacklist(for host: String) -> String {
        isCanonicalSite(host) ? "young -rating:s\ngore\nscat\nwatersports" : ""
    }
    static func homeQuery(for host: String) -> String { isCanonicalSite(host) ? "score:>=20" : "" }
}
