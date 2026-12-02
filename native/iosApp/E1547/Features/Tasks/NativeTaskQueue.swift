import Foundation
import Observation
import SwiftUI
import UIKit

@MainActor protocol NativeTaskRemote {
    func post(id: Int64) async throws -> Post
    func setFavorite(id: Int64, favorite: Bool) async throws
    func vote(id: Int64, score: Int, noUnvote: Bool) async throws
    func close()
}
extension NativeAPI: NativeTaskRemote {}

struct NativeTaskBatchProgress: Equatable {
    let processed: Int
    let total: Int
    let fraction: Double
}

@MainActor @Observable final class NativeTaskQueue {
    let repository: NativeTaskRepository
    private(set) var revision = UUID()
    private(set) var fractions: [UUID: Double] = [:]
    private(set) var batch: NativeTaskBatchProgress?
    private(set) var error: NativeTaskError?
    @ObservationIgnored private let store: IdentityStore
    @ObservationIgnored private let photos: any PhotoLibraryWriting
    @ObservationIgnored private let downloader: any QueuedOriginalDownloading
    @ObservationIgnored private let files: TaskFileStorage
    @ObservationIgnored private let makeRemote: @MainActor (Identity, IdentitySecrets) -> any NativeTaskRemote
    @ObservationIgnored private weak var session: AccountSession?
    @ObservationIgnored private var identity: Identity?
    @ObservationIgnored private var sessionGeneration: UUID?
    @ObservationIgnored private var networkRevision: UUID?
    @ObservationIgnored private var epoch = UUID()
    @ObservationIgnored private var replacingData = false
    @ObservationIgnored private var foreground = true
    @ObservationIgnored private var prepared = false
    @ObservationIgnored private var workers: [Int: QueueWorker] = [:]
    @ObservationIgnored private var jobs: [UUID: QueueJob] = [:]
    @ObservationIgnored private var batchIDs: Set<UUID> = []
    @ObservationIgnored private var processedIDs: Set<UUID> = []
    @ObservationIgnored private var linger: Task<Void, Never>?
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var pendingReconciliation: [UUID: QueueReconciliation] = [:]
    @ObservationIgnored private var reconciling: [Int64: QueueReconcileJob] = [:]

    init(store: IdentityStore, photos: any PhotoLibraryWriting = SystemPhotoLibraryWriter(),
         files: TaskFileStorage? = nil, downloader: (any QueuedOriginalDownloading)? = nil,
         makeRemote: @escaping @MainActor (Identity, IdentitySecrets) -> any NativeTaskRemote = { NativeAPI(identity: $0, secrets: $1) }) {
        self.store = store; repository = NativeTaskRepository(store: store)
        let storage = files ?? store.taskFileStorage
        self.photos = photos; self.files = storage; self.downloader = downloader ?? QueuedOriginalDownloader(files: storage)
        self.makeRemote = makeRemote
        prepare()
    }
    static func errorMessage(_ error: Error) -> LocalizedStringKey { NativeTaskError.classify(error).message }

    @discardableResult func enqueue(posts: [Post], action: NativeTaskAction, identity: Identity, upvote: Bool = false) async throws -> [UUID] {
        guard prepared, !replacingData else { throw NativeTaskError.storage }
        guard store.identities.contains(identity) else { throw NativeTaskError.accountChanged }
        var failure: NativeTaskError?
        if action == .download, !(await photos.requestAuthorization()) { failure = .photosDenied }
        try Task.checkCancellation()
        guard store.identities.contains(identity) else { throw NativeTaskError.accountChanged }
        let ids = try repository.enqueue(posts: posts, action: action, identity: identity, upvote: upvote, failure: failure)
        if self.identity == identity {
            linger?.cancel(); linger = nil; batchIDs.formUnion(ids)
            if failure != nil { processedIDs.formUnion(ids) }
        }
        store.recordDiagnostic(source: "tasks", event: "tasks.enqueued", attributes: ["identityID": .string(identity.id.uuidString), "count": .integer(Int64(ids.count)), "action": .string(action.rawValue)])
        changed(); kick(); return ids
    }
    func configure(session: AccountSession) {
        self.session = session
        let next = session.state == .ready ? session.identity : nil
        activate(identity: next, generation: session.generation)
    }
    func activate(identity next: Identity?, generation: UUID) {
        guard !replacingData else { return }
        let revision = next.map { store.networkRevision(for: $0.id) }
        guard next != identity || generation != sessionGeneration || revision != networkRevision else { reconcilePending(); kick(); return }
        pauseCurrent()
        identity = next; sessionGeneration = generation; networkRevision = revision; epoch = UUID()
        linger?.cancel(); linger = nil
        batchIDs = []; processedIDs = []; batch = nil
        guard prepared, let next else { changed(); return }
        do {
            try repository.resume(identity: next)
            for file in try repository.sweep(identityID: next.id) { files.remove(file) }
            let pending = try repository.all(identityID: next.id).filter { $0.status == .pending }
            batchIDs.formUnion(pending.map(\.id)); error = nil
        } catch { self.error = .storage }
        changed(); reconcilePending(); kick()
    }
    func sceneChanged(_ phase: ScenePhase) {
        foreground = phase == .active
        if foreground {
            endBackgroundTask()
            if let identity { do { try repository.resume(identity: identity) } catch { self.error = .storage } }
            if let session { configure(session: session) }; kick()
        }
        else if phase == .background, !jobs.isEmpty, backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "native.originals") { @Sendable [weak self] in
                Task { @MainActor in self?.pauseCurrent(); self?.endBackgroundTask() }
            }
            if backgroundTask == .invalid { pauseCurrent() }
        }
    }
    func cancel(_ task: NativeQueuedTask) {
        do {
            if try repository.cancel(id: task.id, identityID: task.owner.id) {
                jobs[task.id]?.task.cancel(); processedIDs.insert(task.id); changed()
            }
        } catch { self.error = .storage }
    }
    func cancelAll(identityID: UUID) {
        do { for task in try repository.all(identityID: identityID) where task.status.cancellable { cancel(task) } }
        catch { self.error = .storage }
    }
    func retry(_ task: NativeQueuedTask) async {
        do {
            guard store.identities.contains(task.owner) else { throw NativeTaskError.accountChanged }
            var restoredPost: Post?
            if task.action == .download, task.error == .restored || task.fileURL == nil {
                let revision = store.networkRevision(for: task.owner.id)
                let secrets = try store.secrets(for: task.owner.id)
                if task.owner.username != nil, (secrets.apiKey ?? "").isEmpty { throw NativeTaskError.authentication }
                let remote = makeRemote(task.owner, secrets)
                defer { remote.close() }
                restoredPost = try await remote.post(id: task.postID)
                try Task.checkCancellation()
                guard store.identities.contains(task.owner), store.networkRevision(for: task.owner.id) == revision else { throw NativeTaskError.accountChanged }
            }
            if task.action == .download, !(await photos.requestAuthorization()) { throw NativeTaskError.photosDenied }
            if let id = try repository.retry(id: task.id, identityID: task.owner.id, restoredPost: restoredPost) {
                if identity == task.owner { linger?.cancel(); linger = nil; batchIDs.insert(id) }
                error = nil; changed(); kick()
            }
        } catch { self.error = NativeTaskError.classify(error); changed() }
    }
    func dismiss(_ task: NativeQueuedTask) {
        do { for file in try repository.remove(ids: [task.id], identityID: task.owner.id) { files.remove(file) }; changed() }
        catch { self.error = .storage }
    }
    func clearDone(identityID: UUID) {
        do { for file in try repository.remove(ids: nil, identityID: identityID, clearDone: true) { files.remove(file) }; changed() }
        catch { self.error = .storage }
    }
    func localOriginal(_ task: NativeQueuedTask) -> URL? { files.existing(task.localFile, identityID: task.owner.id) }
    func identityRemoved(_ id: UUID) {
        pendingReconciliation[id] = nil
        if identity?.id == id { pauseCurrent(); identity = nil }
        if !jobs.values.contains(where: { $0.owner.id == id }) { files.removeIdentity(id) }; changed()
    }
    var hasUncancellableSave: Bool { jobs.values.contains(where: \.saving) }
    func prepareForDataReplacement() async throws {
        guard !hasUncancellableSave else { throw BackupError.photosSaving }
        replacingData = true
        pauseCurrent(); identity = nil; sessionGeneration = nil; networkRevision = nil
        pendingReconciliation = [:]
        await waitForIdle()
        batchIDs = []; processedIDs = []; batch = nil; linger?.cancel(); linger = nil
    }
    func resumeAfterDataReplacement(session: AccountSession) {
        if let referenced = try? repository.referencedFiles() { files.pruneUnreferenced(keeping: referenced) }
        replacingData = false; configure(session: session)
    }
    func waitForIdle() async {
        while !workers.isEmpty || !jobs.isEmpty || !reconciling.isEmpty {
            let workers = workers.values.map(\.task), jobs = jobs.values.map(\.task), reads = reconciling.values.map(\.task)
            for task in workers { await task.value }
            for task in jobs { await task.value }
            for task in reads { await task.value }
            await Task.yield()
        }
    }
    private func prepare() {
        do { try repository.recoverAfterRestart(); files.pruneUnreferenced(keeping: try repository.referencedFiles()); prepared = true }
        catch { self.error = .storage }
    }
    private func pauseCurrent() {
        epoch = UUID()
        for job in reconciling.values { job.task.cancel() }; reconciling = [:]
        for worker in workers.values { worker.task.cancel() }; workers = [:]
        if let identity {
            do {
                _ = try repository.pause(identityID: identity.id)
                for job in jobs.values where job.owner == identity && !job.saving { job.task.cancel() }
            }
            catch { self.error = .storage }
        }
        changed()
    }
    private func kick() {
        guard prepared, !replacingData, foreground, let identity, let networkRevision else { return }
        for lane in 0..<5 where workers[lane] == nil {
            let epoch = epoch
            let task = Task { [weak self] in await self?.work(lane: lane, identity: identity, networkRevision: networkRevision, epoch: epoch) }
            workers[lane] = QueueWorker(epoch: epoch, task: task)
        }
    }
    private func work(lane: Int, identity: Identity, networkRevision: UUID, epoch: UUID) async {
        defer {
            if workers[lane]?.epoch == epoch { workers[lane] = nil }
            if lane == 4 { reconcilePending() }
            finishBackgroundIfIdle()
        }
        while foreground, self.epoch == epoch, !Task.isCancelled {
            do {
                guard let task = try repository.claim(identity: identity, downloads: lane < 4) else { return }
                batchIDs.insert(task.id)
                let work = Task { await self.process(task, networkRevision: networkRevision, epoch: epoch) }
                jobs[task.id] = QueueJob(owner: identity, postID: task.postID, mutates: task.action != .download, attempt: task.attempt, task: work)
                changed(); await work.value
                if jobs[task.id]?.attempt == task.attempt { jobs[task.id] = nil; fractions[task.id] = nil }
                if !store.identities.contains(where: { $0.id == task.owner.id }), !jobs.values.contains(where: { $0.owner.id == task.owner.id }) { files.removeIdentity(task.owner.id) }
                if self.identity == identity { processedIDs.insert(task.id) }
                changed(); reconcilePending()
            } catch { self.error = NativeTaskError.classify(error); changed(); return }
        }
    }
    private func process(_ task: NativeQueuedTask, networkRevision: UUID, epoch: UUID) async {
        var api: (any NativeTaskRemote)?
        var downloaded: URL?
        var handedToPhotos = false
        defer { api?.close(); if let downloaded, !handedToPhotos { files.remove(downloaded) } }
        do {
            try check(task, networkRevision: networkRevision, epoch: epoch)
            let secrets = try store.secrets(for: task.owner.id)
            let remote = makeRemote(task.owner, secrets); api = remote
            let post = try await remote.post(id: task.postID)
            try check(task, networkRevision: networkRevision, epoch: epoch)
            if task.action == .download {
                remote.close(); api = nil
                guard task.fileURL != nil, post.fileURL != nil, !post.isDeleted else { throw NativeTaskError.missingFile }
                guard photos.authorized else { throw NativeTaskError.photosDenied }
                // Queue entries are explicit user requests, including page-level allowances.
                store.recordDiagnostic(.debug, source: "tasks", event: "task.download.started", attributes: ["taskID": .string(task.id.uuidString), "postID": .integer(post.id)])
                let existing = task.fileURL == post.fileURL ? files.existing(task.localFile, identityID: task.owner.id) : nil
                let file: URL
                if let existing { file = existing }
                else {
                    file = try await downloader.download(post: post, task: task, context: MediaRequestContext(identity: task.owner, secrets: secrets)) { [weak self] progress in
                        Task { @MainActor in
                            guard self?.epoch == epoch, self?.jobs[task.id]?.attempt == task.attempt else { return }
                            self?.fractions[task.id] = progress; self?.changed(updateRows: false)
                        }
                    }
                    downloaded = file
                }
                try check(task, networkRevision: networkRevision, epoch: epoch)
                guard photos.authorized else { throw NativeTaskError.photosDenied }
                guard try repository.saving(task, file: file) else { throw CancellationError() }
                handedToPhotos = true; jobs[task.id]?.saving = true; changed()
                if let previous = files.existing(task.localFile, identityID: task.owner.id), previous != file { files.remove(previous) }
                // PhotoKit's commit cannot be cancelled once handed to the OS.
                // The Saving state makes that boundary visible; restart leaves
                // an unknown save paused instead of creating another asset.
                try await photos.save(file: file, filename: task.filename, fileExtension: post.fileExtension)
                _ = try repository.completed(task)
            } else {
                guard task.owner.username != nil else { throw NativeTaskError.authentication }
                let desired = task.action == .favorite
                guard post.favoriteStateKnown else {
                    try repository.awaitingReconciliation(task); return
                }
                if post.favorited != desired {
                    if task.requiresReconciliation && !task.allowsReplay {
                        try repository.awaitingReconciliation(task); return
                    }
                    guard try repository.beginMutation(task) else { throw CancellationError() }
                    do {
                        try await remote.setFavorite(id: post.id, favorite: desired)
                    }
                    catch {
                        try check(task, networkRevision: networkRevision, epoch: epoch)
                        let failure = NativeTaskError.classify(error)
                        if [.authentication, .challenge, .forbidden, .rateLimited, .missingFile].contains(failure) { throw failure }
                        guard let current = try? await remote.post(id: post.id) else { throw NativeTaskError.unknownWrite }
                        guard current.favoriteStateKnown else {
                            try repository.awaitingReconciliation(task); return
                        }
                        guard current.favorited == desired else { throw NativeTaskError.unknownWrite }
                    }
                    try check(task, networkRevision: networkRevision, epoch: epoch)
                }
                try check(task, networkRevision: networkRevision, epoch: epoch)
                guard try repository.completed(task) else { throw CancellationError() }
                rememberReconciliation(postID: post.id, owner: task.owner)
                fractions[task.id] = 1; changed()
                if desired, task.upvote, !task.requiresReconciliation {
                    // This secondary write is never replayed after an unknown
                    // favorite outcome, and its failure cannot undo the favorite.
                    try? await remote.vote(id: post.id, score: 1, noUnvote: true)
                }
            }
            store.recordDiagnostic(source: "tasks", event: "task.completed", attributes: ["taskID": .string(task.id.uuidString), "action": .string(task.action.rawValue)])
        } catch is CancellationError { try? repository.interrupted(task) }
        catch {
            let failure = NativeTaskError.classify(error)
            try? repository.failed(task, error: failure)
            store.recordDiagnostic(.warning, source: "tasks", event: "task.failed", attributes: ["taskID": .string(task.id.uuidString), "reason": .string(failure.rawValue)])
        }
    }
    private func check(_ task: NativeQueuedTask, networkRevision: UUID, epoch: UUID) throws {
        try Task.checkCancellation()
        guard self.epoch == epoch, identity == task.owner, store.identities.contains(task.owner), store.networkRevision(for: task.owner.id) == networkRevision,
              let current = try repository.current(id: task.id, identityID: task.owner.id), current.attempt == task.attempt, current.status == .running else { throw CancellationError() }
    }
    private func rememberReconciliation(postID: Int64, owner: Identity) {
        if pendingReconciliation[owner.id]?.owner != owner { pendingReconciliation[owner.id] = QueueReconciliation(owner: owner, versions: [:]) }
        pendingReconciliation[owner.id]?.versions[postID] = UUID()
    }
    private func reconcilePending() {
        guard let session, let owner = session.identity, session.state == .ready, let api = session.api,
              let pending = pendingReconciliation[owner.id] else { return }
        guard pending.owner == owner else { pendingReconciliation[owner.id] = nil; return }
        let generation = session.generation
        for (id, version) in pending.versions where reconciling[id] == nil && !jobs.values.contains(where: { $0.owner == owner && $0.mutates && $0.postID == id }) {
            let token = UUID()
            let task = Task { [weak self] in
                let accepted = await api.postMutations.reconcileAfterWrites(id: id, api: api)
                guard let self, self.reconciling[id]?.token == token else { return }
                self.reconciling[id] = nil
                if accepted, !Task.isCancelled, session.identity == owner, session.generation == generation,
                   self.pendingReconciliation[owner.id]?.versions[id] == version {
                    self.pendingReconciliation[owner.id]?.versions[id] = nil
                } else if self.pendingReconciliation[owner.id]?.versions[id] != version {
                    self.reconcilePending()
                }
            }
            reconciling[id] = QueueReconcileJob(token: token, task: task)
        }
    }
    private func changed(updateRows: Bool = true) {
        if updateRows { revision = UUID() }
        guard !batchIDs.isEmpty else { return }
        let processed = processedIDs.intersection(batchIDs).count
        let partial = fractions.filter { batchIDs.contains($0.key) && !processedIDs.contains($0.key) }.values.reduce(0, +)
        batch = NativeTaskBatchProgress(processed: processed, total: batchIDs.count, fraction: min(1, (Double(processed) + partial) / Double(batchIDs.count)))
        if processed == batchIDs.count, linger == nil {
            linger = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(2)); try Task.checkCancellation() } catch { return }
                self?.batch = nil; self?.batchIDs = []; self?.processedIDs = []; self?.linger = nil
            }
        }
    }
    private func finishBackgroundIfIdle() { if jobs.isEmpty { endBackgroundTask() } }
    private func endBackgroundTask() {
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
    }
}

private struct QueueWorker { let epoch: UUID; let task: Task<Void?, Never> }
private struct QueueJob { let owner: Identity; let postID: Int64; let mutates: Bool; let attempt: UUID?; let task: Task<Void, Never>; var saving = false }
private struct QueueReconciliation { let owner: Identity; var versions: [Int64: UUID] }
private struct QueueReconcileJob { let token: UUID; let task: Task<Void, Never> }
