import Foundation
import Observation
import OSLog

/// App-owned local activity; never borrows a foreground account's API client.
@MainActor @Observable final class NativeActivity {
    let store: IdentityStore
    let follows: FollowRepository
    let history: HistoryRepository
    private(set) var revision = UUID()
    private(set) var progress: [UUID: FollowProgress] = [:]
    private(set) var errors: [UUID: NativeAPIError] = [:]
    @ObservationIgnored private var replacingData = false
    @ObservationIgnored private var jobs: [UUID: FollowJob] = [:]
    @ObservationIgnored private var pendingRefresh: [UUID: Bool] = [:]
    private let logger = Logger(subsystem: "me.alexsyw.e1547", category: "local-activity")
    init(store: IdentityStore) {
        self.store = store; follows = FollowRepository(store: store); history = HistoryRepository(store: store)
    }
    func start(_ identity: Identity, force: Bool = false) {
        guard !replacingData else { return }
        guard jobs[identity.id] == nil else { pendingRefresh[identity.id] = (pendingRefresh[identity.id] ?? false) || force; return }
        Task { _ = await sync(identity, force: force, notifications: false) }
    }
    func sync(_ identity: Identity, force: Bool = false, notifications: Bool) async -> Bool {
        guard !replacingData else { return false }
        if let job = jobs[identity.id] { return await job.task.value }
        let token = UUID()
        let task = Task { await self.perform(identity, force: force, notifications: notifications) }
        jobs[identity.id] = FollowJob(token: token, task: task)
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { @MainActor [weak self] in
                guard self?.jobs[identity.id]?.token == token else { return }
                self?.cancel(identity.id)
            }
        }
        if jobs[identity.id]?.token == token { jobs[identity.id] = nil }
        if let force = pendingRefresh.removeValue(forKey: identity.id), store.identities.contains(identity) { start(identity, force: force) }
        return result
    }
    func cancelAllAndWait() async {
        replacingData = true
        pendingRefresh = [:]; history.cancel()
        let tasks = jobs.values.map(\.task)
        for task in tasks { task.cancel() }
        for task in tasks { _ = await task.value }
        jobs = [:]; progress = [:]; errors = [:]
    }
    func resumeAfterDataReplacement() { replacingData = false }
    func cancel(_ id: UUID) { pendingRefresh[id] = nil; jobs[id]?.task.cancel() }
    func changed() {
        let identities = Set(store.identities.map(\.id))
        for id in jobs.keys where !identities.contains(id) { cancel(id) }
        errors = errors.filter { identities.contains($0.key) }
        revision = UUID()
        Task { await FollowNotifications.shared.reconcile(store: store) }
        FollowRefresh.schedule(store: store)
    }
    func record(_ request: HistoryRequest, identityID: UUID) {
        do { if try history.add(request, identityID: identityID) { revision = UUID() } }
        catch { logger.error("history_write_failed") }
    }
    func visited(expression: String, posts: [Post], pool: NativePool? = nil, identityID: UUID) {
        do {
            let ids = try follows.markRead(expression: expression, posts: posts, pool: pool, identityID: identityID)
            FollowNotifications.shared.remove(identityID: identityID, followIDs: ids)
            revision = UUID()
        } catch { logger.error("follow_visit_failed") }
    }
    private func perform(_ identity: Identity, force: Bool, notifications: Bool) async -> Bool {
        errors[identity.id] = nil; progress[identity.id] = FollowProgress(completed: 0, total: 0)
        defer { progress[identity.id] = nil; revision = UUID() }
        var api: NativeAPI?
        do {
            try Task.checkCancellation()
            guard store.identities.contains(identity) else { throw CancellationError() }
            let records = try follows.all(for: identity.id)
            let pending = try FollowNotificationOutbox(store: store).pending(identityID: identity.id)
            let hasPending = notifications && !pending.isEmpty
            guard force || hasPending || records.contains(where: { $0.isDue(at: .now) }) else { return true }
            let networkRevision = store.networkRevision(for: identity.id)
            let secrets = try store.secrets(for: identity.id)
            let remote = NativeAPI(identity: identity, secrets: secrets); api = remote
            defer { remote.close() }
            _ = try await remote.status()
            try Task.checkCancellation()
            guard store.identities.contains(identity), store.networkRevision(for: identity.id) == networkRevision else { throw CancellationError() }
            let context = MediaRequestContext(identity: identity, secrets: secrets)
            if notifications { try await FollowNotifications.shared.drain(identity: identity, networkRevision: networkRevision, store: store, context: context) }
            var syncFailure: Error?
            do {
                _ = try await FollowSyncEngine(identity: identity, repository: follows, remote: remote).run(force: force, queueNotifications: notifications) { completed, total in
                    self.progress[identity.id] = FollowProgress(completed: completed, total: total)
                    self.revision = UUID()
                }
            } catch {
                try Task.checkCancellation()
                syncFailure = error
            }
            // Earlier committed deltas remain deliverable after a later request
            // fails. Cancellation leaves the durable outbox for the next run.
            if notifications { try await FollowNotifications.shared.drain(identity: identity, networkRevision: networkRevision, store: store, context: context) }
            await FollowNotifications.shared.reconcile(store: store)
            try Task.checkCancellation()
            if let syncFailure { throw syncFailure }
            store.recordDiagnostic(source: "follows", event: "follow.refresh.completed", attributes: ["identityID": .string(identity.id.uuidString)])
            return true
        } catch is CancellationError { api?.close(); return false }
        catch {
            api?.close(); errors[identity.id] = error as? NativeAPIError ?? .storage
            logger.notice("follow_sync_failed")
            store.recordDiagnostic(.warning, source: "follows", event: "follow.refresh.failed", attributes: ["identityID": .string(identity.id.uuidString)])
            return false
        }
    }
}

struct FollowProgress: Equatable { let completed: Int; let total: Int }
private struct FollowJob { let token: UUID; let task: Task<Bool, Never> }

@MainActor @Observable final class AppServices {
    static let shared = AppServices()
    @ObservationIgnored private var loaded: IdentityStore?
    private(set) var preferenceError = false
    @ObservationIgnored lazy var diagnostics: NativeDiagnostics = {
        let storage: URL
        let exports: URL
        #if DEBUG
        if let fixture = DebugUIFixture.active {
            storage = fixture.directory.appending(path: "Diagnostics", directoryHint: .isDirectory)
            exports = fixture.directory.appending(path: "DiagnosticExports", directoryHint: .isDirectory)
        } else {
            storage = URL.applicationSupportDirectory.appending(path: "Diagnostics", directoryHint: .isDirectory)
            exports = URL.temporaryDirectory.appending(path: "DiagnosticExports", directoryHint: .isDirectory)
        }
        #else
        storage = URL.applicationSupportDirectory.appending(path: "Diagnostics", directoryHint: .isDirectory)
        exports = URL.temporaryDirectory.appending(path: "DiagnosticExports", directoryHint: .isDirectory)
        #endif
        var configuration = NativeDiagnosticsConfiguration(storageDirectory: storage, exportDirectory: exports)
        configuration.verbose = defaults.bool(forKey: "diagnostics.verbose")
        configuration.consoleEnabled = backgroundEnabled
        return NativeDiagnostics(configuration: configuration)
    }()
    @ObservationIgnored lazy var lock: AppLockController = {
        #if DEBUG
        if let fixture = DebugUIFixture.active {
            // UI tests cannot wait out the relock delay; the delay itself is covered by unit tests.
            return AppLockController(storage: fixture.pinStorage, authentication: UnavailableDeviceAuthentication(), defaults: defaults, diagnostics: diagnostics, relockAfter: .zero)
        }
        #endif
        return AppLockController(storage: InstallationPINStorage(directory: URL.applicationSupportDirectory.appending(path: "Privacy", directoryHint: .isDirectory)), authentication: SystemDeviceAuthentication(), defaults: defaults, diagnostics: diagnostics)
    }()
    @ObservationIgnored lazy var privacy = AppPrivacyCoordinator(lock: lock, defaults: defaults)
    var defaults: UserDefaults {
        #if DEBUG
        if let fixture = DebugUIFixture.active { return fixture.defaults }
        #endif
        return .standard
    }
    var backgroundEnabled: Bool {
        #if DEBUG
        if DebugUIFixture.active != nil { return false }
        #endif
        return true
    }
    func clearPreferenceError() { preferenceError = false }
    func writePreference(_ value: PortablePreferenceValue, key: String) -> Bool {
        do { try store().writePreference(value, key: key); preferenceError = false; return true }
        catch { preferenceError = true; return false }
    }
    func store() throws -> IdentityStore {
        if let loaded { return loaded }
        #if DEBUG
        if let fixture = DebugUIFixture.active {
            let value = try fixture.makeStore()
            Task { await diagnostics.setVerbose(defaults.bool(forKey: "diagnostics.verbose")) }
            value.diagnostics = diagnostics; value.preferenceWriteFailed = { [weak self] in self?.preferenceError = true }; loaded = value; return value
        }
        #endif
        let value = try IdentityStore(container: NativeSchema.container())
        Task { await diagnostics.setVerbose(defaults.bool(forKey: "diagnostics.verbose")) }
        value.diagnostics = diagnostics; value.preferenceWriteFailed = { [weak self] in self?.preferenceError = true }; loaded = value; return value
    }
}
