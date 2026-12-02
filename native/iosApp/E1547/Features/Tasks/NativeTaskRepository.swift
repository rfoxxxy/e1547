import Foundation
import SwiftData

@MainActor final class NativeTaskRepository {
    let store: IdentityStore
    init(store: IdentityStore) { self.store = store }
    func all(identityID: UUID) throws -> [NativeQueuedTask] {
        let context = ModelContext(store.persistence)
        return try context.fetch(FetchDescriptor<NativeTaskRecord>(predicate: #Predicate { $0.identityID == identityID }, sortBy: [SortDescriptor(\.createdAt, order: .reverse), SortDescriptor(\.id)]))
            .map(Self.value)
    }
    func enqueue(posts: [Post], action: NativeTaskAction, identity: Identity, upvote: Bool, failure: NativeTaskError? = nil) throws -> [UUID] {
        guard store.identities.contains(identity) else { throw NativeTaskError.accountChanged }
        let context = ModelContext(store.persistence)
        // Skip a post whose lane already has this action queued. Main-actor
        // serialization and one save make the check and insert atomic.
        var queued = try queuedActions(identityID: identity.id, in: context)
        let rows = posts.compactMap { post -> NativeTaskRecord? in
            let lane = action.lane(postID: post.id)
            guard queued[lane] != action else { return nil }
            queued[lane] = action
            return NativeTaskRecord(post: post, action: action, identity: identity, upvote: upvote)
        }
        for row in rows {
            if let failure { row.status = NativeTaskStatus.failed.rawValue; row.errorCode = failure.rawValue; row.finishedAt = .now }
            context.insert(row)
        }
        try context.save(); return rows.map(\.id)
    }
    /// Main-actor serialization and one save make the FIFO claim atomic.
    func claim(identity: Identity, downloads: Bool) throws -> NativeQueuedTask? {
        let context = ModelContext(store.persistence), identityID = identity.id
        let pending = NativeTaskStatus.pending.rawValue
        let rows = try context.fetch(FetchDescriptor<NativeTaskRecord>(predicate: #Predicate { $0.identityID == identityID && $0.status == pending }, sortBy: [SortDescriptor(\.createdAt), SortDescriptor(\.id)]))
        for row in rows where (row.action == NativeTaskAction.download.rawValue) == downloads {
            guard row.ownerHost == identity.host, row.ownerUsername == identity.username else {
                row.status = NativeTaskStatus.paused.rawValue; row.errorCode = NativeTaskError.accountChanged.rawValue
                continue
            }
            row.status = NativeTaskStatus.running.rawValue; row.attempt = UUID(); row.startedAt = .now; row.updatedAt = .now
            try context.save(); return try Self.value(row)
        }
        if context.hasChanges { try context.save() }
        return nil
    }
    func current(id: UUID, identityID: UUID) throws -> NativeQueuedTask? {
        let context = ModelContext(store.persistence)
        return try row(id, identityID: identityID, in: context).map(Self.value)
    }
    func saving(_ task: NativeQueuedTask, file: URL) throws -> Bool {
        let context = ModelContext(store.persistence)
        guard let row = try ownedAttempt(task, in: context), row.status == NativeTaskStatus.running.rawValue else { return false }
        row.status = NativeTaskStatus.saving.rawValue; row.localFile = file.path; row.updatedAt = .now
        try context.save(); return true
    }
    func completed(_ task: NativeQueuedTask) throws -> Bool {
        let context = ModelContext(store.persistence)
        guard let row = try ownedAttempt(task, in: context), [NativeTaskStatus.running.rawValue, NativeTaskStatus.saving.rawValue].contains(row.status) else { return false }
        row.status = NativeTaskStatus.completed.rawValue; row.finishedAt = .now; row.updatedAt = .now
        row.errorCode = nil; row.requiresReconciliation = false
        try context.save(); return true
    }
    func beginMutation(_ task: NativeQueuedTask) throws -> Bool {
        let context = ModelContext(store.persistence)
        guard let row = try ownedAttempt(task, in: context), row.status == NativeTaskStatus.running.rawValue else { return false }
        // Persist uncertainty before sending bytes, not merely on FIFO claim.
        row.requiresReconciliation = true; row.allowsReplay = false; row.updatedAt = .now
        try context.save(); return true
    }
    func failed(_ task: NativeQueuedTask, error: NativeTaskError) throws {
        let context = ModelContext(store.persistence)
        guard let row = try ownedAttempt(task, in: context), [NativeTaskStatus.running.rawValue, NativeTaskStatus.saving.rawValue].contains(row.status) else { return }
        row.status = NativeTaskStatus.failed.rawValue; row.errorCode = error.rawValue; row.finishedAt = .now; row.updatedAt = .now
        try context.save()
    }
    func awaitingReconciliation(_ task: NativeQueuedTask) throws {
        let context = ModelContext(store.persistence)
        guard let row = try ownedAttempt(task, in: context), row.status == NativeTaskStatus.running.rawValue else { return }
        row.status = NativeTaskStatus.paused.rawValue; row.errorCode = NativeTaskError.unknownWrite.rawValue
        row.requiresReconciliation = true; row.allowsReplay = false; row.attempt = nil; row.updatedAt = .now
        try context.save()
    }
    func interrupted(_ task: NativeQueuedTask) throws {
        let context = ModelContext(store.persistence)
        guard let row = try ownedAttempt(task, in: context), row.status == NativeTaskStatus.running.rawValue else { return }
        row.status = NativeTaskStatus.paused.rawValue; row.attempt = nil; row.updatedAt = .now
        if row.requiresReconciliation { row.errorCode = NativeTaskError.unknownWrite.rawValue }
        try context.save()
    }
    @discardableResult func cancel(id: UUID, identityID: UUID) throws -> Bool {
        let context = ModelContext(store.persistence)
        guard let row = try row(id, identityID: identityID, in: context), NativeTaskStatus(rawValue: row.status)?.cancellable == true else { return false }
        row.status = NativeTaskStatus.cancelled.rawValue; row.attempt = nil; row.finishedAt = .now; row.updatedAt = .now
        try context.save(); return true
    }
    /// Pause invalidates completion tokens before actual transfers are cancelled.
    /// A Photos transaction already handed to the OS cannot be cancelled.
    func pause(identityID: UUID) throws -> [UUID] {
        let context = ModelContext(store.persistence)
        let rows = try context.fetch(FetchDescriptor<NativeTaskRecord>(predicate: #Predicate { $0.identityID == identityID }))
        var ids: [UUID] = []
        for row in rows where row.status == NativeTaskStatus.running.rawValue || row.status == NativeTaskStatus.pending.rawValue {
            ids.append(row.id); row.status = NativeTaskStatus.paused.rawValue; row.attempt = nil; row.updatedAt = .now
        }
        try context.save(); return ids
    }
    func resume(identity: Identity) throws {
        let context = ModelContext(store.persistence), identityID = identity.id
        let rows = try context.fetch(FetchDescriptor<NativeTaskRecord>(predicate: #Predicate { $0.identityID == identityID }))
        for row in rows where row.status == NativeTaskStatus.paused.rawValue && row.ownerHost == identity.host && row.ownerUsername == identity.username && row.errorCode != NativeTaskError.unknownPhotoSave.rawValue && row.errorCode != NativeTaskError.restored.rawValue {
            row.status = NativeTaskStatus.pending.rawValue; row.errorCode = nil; row.updatedAt = .now
        }
        try context.save()
    }
    func recoverAfterRestart() throws {
        let context = ModelContext(store.persistence)
        for row in try context.fetch(FetchDescriptor<NativeTaskRecord>()) {
            if row.status == NativeTaskStatus.running.rawValue {
                row.status = NativeTaskStatus.paused.rawValue; row.attempt = nil
                if row.requiresReconciliation { row.allowsReplay = false }
            } else if row.status == NativeTaskStatus.saving.rawValue {
                row.status = NativeTaskStatus.paused.rawValue; row.errorCode = NativeTaskError.unknownPhotoSave.rawValue; row.attempt = nil
            }
        }
        try context.save()
    }
    func retry(id: UUID, identityID: UUID, restoredPost: Post? = nil) throws -> UUID? {
        let context = ModelContext(store.persistence)
        guard let old = try row(id, identityID: identityID, in: context),
              [NativeTaskStatus.failed.rawValue, NativeTaskStatus.cancelled.rawValue, NativeTaskStatus.paused.rawValue].contains(old.status),
              let action = NativeTaskAction(rawValue: old.action) else { return nil }
        if let existing = try queuedRow(action.lane(postID: old.postID), identityID: identityID, in: context), existing.action == old.action {
            context.delete(old); try context.save(); return existing.id
        }
        var post = Post(id: old.postID, previewURL: old.previewURL.flatMap(URL.init(string:)), fileURL: old.fileURL.flatMap(URL.init(string:)), mediaVariants: [])
        post.fileExtension = old.fileExtension
        if let restoredPost { post = restoredPost }
        let next = NativeTaskRecord(post: post, action: action, identity: Identity(id: old.identityID, host: old.ownerHost, username: old.ownerUsername), upvote: old.upvote)
        if restoredPost == nil { next.filename = old.filename }; next.localFile = restoredPost == nil ? old.localFile : nil; next.requiresReconciliation = old.requiresReconciliation; next.allowsReplay = true
        context.insert(next); context.delete(old); try context.save(); return next.id
    }
    func remove(ids: Set<UUID>?, identityID: UUID, clearDone: Bool = false) throws -> [URL] {
        let context = ModelContext(store.persistence)
        let rows = try context.fetch(FetchDescriptor<NativeTaskRecord>(predicate: #Predicate { $0.identityID == identityID }))
        var files: [URL] = []
        for row in rows {
            guard NativeTaskStatus(rawValue: row.status)?.terminal == true || row.status == NativeTaskStatus.paused.rawValue else { continue }
            if clearDone && ![NativeTaskStatus.completed.rawValue, NativeTaskStatus.cancelled.rawValue].contains(row.status) { continue }
            if let ids, !ids.contains(row.id) { continue }
            if let path = row.localFile { files.append(URL(fileURLWithPath: path)) }
            context.delete(row)
        }
        try context.save(); return files
    }
    func sweep(identityID: UUID, now: Date = .now) throws -> [URL] {
        let context = ModelContext(store.persistence)
        let rows = try context.fetch(FetchDescriptor<NativeTaskRecord>(predicate: #Predicate { $0.identityID == identityID }))
        var files: [URL] = []
        for row in rows {
            guard NativeTaskStatus(rawValue: row.status)?.terminal == true, let finished = row.finishedAt else { continue }
            let age = row.status == NativeTaskStatus.completed.rawValue && row.action == NativeTaskAction.download.rawValue ? 7.0 : 1.0
            if now.timeIntervalSince(finished) > age * 86400 {
                if let path = row.localFile { files.append(URL(fileURLWithPath: path)) }
                context.delete(row)
            }
        }
        try context.save(); return files
    }
    func referencedFiles() throws -> Set<URL> {
        Set(try ModelContext(store.persistence).fetch(FetchDescriptor<NativeTaskRecord>()).compactMap { $0.localFile.map { URL(fileURLWithPath: $0) } })
    }
    /// The latest queued action per lane; running and saving rows still occupy it.
    private func queuedActions(identityID: UUID, in context: ModelContext) throws -> [NativeTaskLane: NativeTaskAction] {
        var queued: [NativeTaskLane: NativeTaskAction] = [:]
        for row in try queuedRows(identityID: identityID, in: context) {
            guard let action = NativeTaskAction(rawValue: row.action) else { continue }
            queued[action.lane(postID: row.postID)] = action
        }
        return queued
    }
    private func queuedRow(_ lane: NativeTaskLane, identityID: UUID, in context: ModelContext) throws -> NativeTaskRecord? {
        try queuedRows(identityID: identityID, in: context).last { NativeTaskAction(rawValue: $0.action)?.lane(postID: $0.postID) == lane }
    }
    private func queuedRows(identityID: UUID, in context: ModelContext) throws -> [NativeTaskRecord] {
        let active = [NativeTaskStatus.pending.rawValue, NativeTaskStatus.running.rawValue, NativeTaskStatus.saving.rawValue]
        return try context.fetch(FetchDescriptor<NativeTaskRecord>(predicate: #Predicate { $0.identityID == identityID }, sortBy: [SortDescriptor(\.createdAt), SortDescriptor(\.id)]))
            .filter { active.contains($0.status) }
    }
    private func row(_ id: UUID, identityID: UUID, in context: ModelContext) throws -> NativeTaskRecord? {
        try context.fetch(FetchDescriptor<NativeTaskRecord>(predicate: #Predicate { $0.id == id && $0.identityID == identityID })).first
    }
    private func ownedAttempt(_ task: NativeQueuedTask, in context: ModelContext) throws -> NativeTaskRecord? {
        guard let row = try row(task.id, identityID: task.owner.id, in: context), row.attempt == task.attempt, task.attempt != nil else { return nil }
        return row
    }
    private static func value(_ row: NativeTaskRecord) throws -> NativeQueuedTask {
        guard let action = NativeTaskAction(rawValue: row.action), let status = NativeTaskStatus(rawValue: row.status) else { throw NativeTaskError.storage }
        return NativeQueuedTask(id: row.id, owner: Identity(id: row.identityID, host: row.ownerHost, username: row.ownerUsername), postID: row.postID,
            action: action, status: status, fileURL: row.fileURL.flatMap(URL.init(string:)), filename: row.filename, fileExtension: row.fileExtension,
            upvote: row.upvote, createdAt: row.createdAt, finishedAt: row.finishedAt, error: row.errorCode.flatMap(NativeTaskError.init(rawValue:)),
            attempt: row.attempt, requiresReconciliation: row.requiresReconciliation, allowsReplay: row.allowsReplay, localFile: row.localFile.map { URL(fileURLWithPath: $0) })
    }
}
