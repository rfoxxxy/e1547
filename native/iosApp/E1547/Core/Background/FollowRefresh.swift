import BackgroundTasks
import Foundation
import OSLog

@MainActor enum FollowRefresh {
    static let identifier = "me.alexsyw.e1547.follows"
    private static var registered = false
    private static let logger = Logger(subsystem: "me.alexsyw.e1547", category: "background")
    /// Called in App.init, before launch completes. OS delivery is best-effort.
    static func register() {
        guard !registered else { return }
        registered = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { @Sendable task in
            let lease = FollowBackgroundLease(task)
            task.expirationHandler = { @Sendable in lease.expire() }
            Task { @MainActor in
                let work = Task { @MainActor in
                    do {
                        let store = try AppServices.shared.store()
                        schedule(store: store)
                        var success = true
                        for identity in store.identities {
                            try Task.checkCancellation()
                            let result = await store.activity.sync(identity, notifications: true)
                            success = success && result
                        }
                        try Task.checkCancellation()
                        schedule(store: store)
                        lease.complete(success: success)
                    } catch { lease.complete(success: false) }
                }
                lease.attach(work)
            }
        }
    }
    static func schedule(store: IdentityStore) {
        guard registered else { return }
        let enabled = store.identities.contains { ((try? store.savedExpressions(for: $0.id)) ?? []).contains { $0.kind != .bookmark } }
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        guard enabled else { return }
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresNetworkConnectivity = true
        request.earliestBeginDate = .now.addingTimeInterval(3600)
        do { try BGTaskScheduler.shared.submit(request) }
        catch { logger.notice("follow_refresh_not_scheduled") }
    }
}

/// The OS expiration callback and main-actor completion may race. This lease
/// owns the BGTask and protects cancellation/one-time completion with a lock.
final class FollowBackgroundLease: @unchecked Sendable {
    private let task: BGTask?
    private let completion: (@Sendable (Bool) -> Void)?
    private let lock = NSLock()
    private var work: Task<Void, Never>?
    private var expired = false
    private var completed = false
    init(_ task: BGTask) { self.task = task; completion = nil }
    init(completion: @escaping @Sendable (Bool) -> Void) { task = nil; self.completion = completion }
    func attach(_ work: Task<Void, Never>) {
        lock.lock(); self.work = work; let cancel = expired; lock.unlock()
        if cancel { work.cancel() }
    }
    func expire() {
        lock.lock(); expired = true; let work = work; lock.unlock()
        work?.cancel(); complete(success: false)
    }
    func complete(success: Bool) {
        lock.lock()
        guard !completed else { lock.unlock(); return }
        completed = true; let result = success && !expired; work = nil; lock.unlock()
        if let task { task.setTaskCompleted(success: result) }
        else { completion?(result) }
    }
}
