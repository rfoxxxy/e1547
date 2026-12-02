import Foundation
import SwiftData

@MainActor enum NativeBackupService {
    static func snapshot(store: IdentityStore) throws -> NativeBackup {
        let context = ModelContext(store.persistence)
        let preferences = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<AccountPreferencesRecord>()).map { ($0.identityID, $0) })
        let local = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<BlacklistOwnershipRecord>()).map { ($0.identityID, $0.localOverride) })
        let pageSizes = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<PageSizeOverrideRecord>()).map { ($0.identityID, $0.pageSize) })
        let historyPreferences = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<HistoryPreferencesRecord>()).map { ($0.identityID, $0) })
        let thumbnails = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<FollowThumbnailRecord>()).map { ($0.followID, $0.postID) })
        let identities = try context.fetch(FetchDescriptor<IdentityRecord>(sortBy: [SortDescriptor(\.createdAt)])).map { row in
            guard let pref = preferences[row.id] else { throw BackupError.storage }
            return BackupIdentity(id: row.id, host: row.host, username: row.username, createdAt: row.createdAt,
                homeQuery: pref.homeQuery, blacklist: pref.blacklist, blacklistIsLocal: local[row.id] ?? false,
                pageSize: pref.pageSize, pageSizeOverride: pageSizes[row.id],
                historyRecording: historyPreferences[row.id]?.recording ?? true, historyTrim: historyPreferences[row.id]?.trim ?? false)
        }
        let follows = try context.fetch(FetchDescriptor<SavedExpressionRecord>(sortBy: [SortDescriptor(\.createdAt)])).map { row in
            guard let kind = SavedExpression.Kind(rawValue: row.kind) else { throw BackupError.storage }
            return BackupFollow(id: row.id, identityID: row.identityID, expression: row.expression, title: row.title, alias: row.alias,
                kind: kind, latestPostID: row.latestPostID, unseenCount: row.unseenCount, thumbnailPostID: thumbnails[row.id], updatedAt: row.updatedAt, createdAt: row.createdAt)
        }
        let history = try context.fetch(FetchDescriptor<HistoryRecord>(sortBy: [SortDescriptor(\.visitedAt)])).map { row in
            guard let category = HistoryRequest.Category(rawValue: row.category), let type = HistoryRequest.Kind(rawValue: row.type) else { throw BackupError.storage }
            return BackupHistory(id: row.id, identityID: row.identityID, visitedAt: row.visitedAt, link: row.link,
                category: category, type: type, title: row.title, subtitle: row.subtitle, thumbnailPostIDs: row.thumbnailPostIDs)
        }
        let tasks = try context.fetch(FetchDescriptor<NativeTaskRecord>(sortBy: [SortDescriptor(\.createdAt)])).map { row in
            guard let action = NativeTaskAction(rawValue: row.action), let status = NativeTaskStatus(rawValue: row.status) else { throw BackupError.storage }
            return BackupTask(id: row.id, identityID: row.identityID, ownerHost: row.ownerHost, ownerUsername: row.ownerUsername,
                postID: row.postID, action: action, status: status, filename: row.filename, fileExtension: row.fileExtension,
                upvote: row.upvote, createdAt: row.createdAt, finishedAt: row.finishedAt, error: row.errorCode.flatMap(NativeTaskError.init(rawValue:)))
        }
        let result = NativeBackup(activeIdentityID: store.activeID, preferences: PortablePreferences(defaults: store.preferenceStorage),
            identities: identities, follows: follows, history: history, tasks: tasks)
        try result.validate(); return result
    }

    static func restore(_ backup: NativeBackup, store: IdentityStore, session: AccountSession) async throws {
        try backup.validate()
        guard !store.tasks.hasUncancellableSave else { throw BackupError.photosSaving }
        let previous = session.identity
        session.invalidateForDataReplacement()
        do {
            try await store.tasks.prepareForDataReplacement()
            await store.activity.cancelAllAndWait()
            try Task.checkCancellation()
            try store.replaceLocalData(with: backup)
            store.recordDiagnostic(source: "backup", event: "backup.restored", attributes: ["identities": .integer(Int64(backup.identities.count))])
        } catch {
            store.activity.resumeAfterDataReplacement()
            if let previous, store.identities.contains(previous) { session.activate(previous) }
            store.tasks.resumeAfterDataReplacement(session: session)
            throw error
        }
        store.activity.resumeAfterDataReplacement()
        if let active = store.active { session.activate(active) }
        store.tasks.resumeAfterDataReplacement(session: session)
        await FollowNotifications.shared.reconcile(store: store)
        await store.diagnostics?.setVerbose(store.preferenceStorage.bool(forKey: "diagnostics.verbose"))
    }

    /// This function touches only one fresh ModelContext. Validation and all
    /// in-flight work cancellation happen before the transaction is constructed.
    static func replaceRecords(_ backup: NativeBackup, in context: ModelContext) throws -> BackupReplacement {
        let identityMap = Dictionary(uniqueKeysWithValues: backup.identities.map { ($0.id, UUID()) })
        let followMap = Dictionary(uniqueKeysWithValues: backup.follows.map { ($0.id, UUID()) })
        try deleteAll(IdentityRecord.self, in: context)
        try deleteAll(AccountPreferencesRecord.self, in: context)
        try deleteAll(AccountCacheRecord.self, in: context)
        try deleteAll(SavedExpressionRecord.self, in: context)
        try deleteAll(HistoryRecord.self, in: context)
        try deleteAll(HistoryPreferencesRecord.self, in: context)
        try deleteAll(BlacklistOwnershipRecord.self, in: context)
        try deleteAll(FollowThumbnailRecord.self, in: context)
        try deleteAll(FollowNotificationOutboxRecord.self, in: context)
        try deleteAll(NativeTaskRecord.self, in: context)
        try deleteAll(PageSizeOverrideRecord.self, in: context)
        try deleteAll(PreferenceImportRecord.self, in: context)
        try deleteAll(RestoredPermissionRecord.self, in: context)
        for value in backup.identities {
            guard let id = identityMap[value.id] else { throw BackupError.invalid }
            let row = IdentityRecord(id: id, host: value.host, username: value.username); row.createdAt = value.createdAt; context.insert(row)
            let preferences = AccountPreferencesRecord(identityID: id, host: value.host)
            preferences.homeQuery = value.homeQuery; preferences.blacklist = value.blacklist; preferences.pageSize = value.pageSize
            context.insert(preferences)
            // The restored text remains authoritative until explicit Pull/Push.
            context.insert(BlacklistOwnershipRecord(identityID: id, localOverride: true))
            if let pageSize = value.pageSizeOverride { context.insert(PageSizeOverrideRecord(identityID: id, pageSize: pageSize)) }
            let history = HistoryPreferencesRecord(identityID: id); history.recording = value.historyRecording; history.trim = value.historyTrim; context.insert(history)
            if backup.follows.contains(where: { $0.identityID == value.id && $0.kind == .notify }) { context.insert(RestoredPermissionRecord(identityID: id)) }
        }
        for value in backup.follows {
            guard let identity = identityMap[value.identityID], let id = followMap[value.id] else { throw BackupError.invalid }
            let row = SavedExpressionRecord(identityID: identity, expression: value.expression, kind: value.kind)
            row.id = id; row.title = value.title; row.alias = value.alias; row.latestPostID = value.latestPostID; row.unseenCount = value.unseenCount
            row.updatedAt = value.updatedAt; row.createdAt = value.createdAt; context.insert(row)
            if let postID = value.thumbnailPostID { context.insert(FollowThumbnailRecord(followID: id, identityID: identity, postID: postID, url: "")) }
        }
        for value in backup.history {
            guard let identity = identityMap[value.identityID] else { throw BackupError.invalid }
            let request = HistoryRequest(visitedAt: value.visitedAt, link: value.link, category: value.category, type: value.type,
                title: value.title, subtitle: value.subtitle, thumbnailPostIDs: value.thumbnailPostIDs)
            context.insert(HistoryRecord(identityID: identity, request: request))
        }
        for value in backup.tasks {
            guard let id = identityMap[value.identityID] else { throw BackupError.invalid }
            var post = Post(id: value.postID, previewURL: nil, fileURL: nil, mediaVariants: []); post.fileExtension = value.fileExtension
            let row = NativeTaskRecord(post: post, action: value.action,
                identity: Identity(id: id, host: value.ownerHost, username: value.ownerUsername), upvote: value.upvote)
            row.filename = value.filename; row.createdAt = value.createdAt; row.finishedAt = value.finishedAt
            if value.status.terminal { row.status = value.status.rawValue; row.errorCode = value.error?.rawValue }
            else { row.status = NativeTaskStatus.paused.rawValue; row.errorCode = NativeTaskError.restored.rawValue; row.finishedAt = nil }
            // Terminal failures/cancellations also need fresh metadata on Retry.
            if value.status != .completed {
                row.errorCode = value.status == .saving || value.error == .unknownPhotoSave
                    ? NativeTaskError.unknownPhotoSave.rawValue : NativeTaskError.restored.rawValue
            }
            row.requiresReconciliation = value.action != .download; row.allowsReplay = false
            context.insert(row)
        }
        guard let active = (backup.activeIdentityID.flatMap { identityMap[$0] }) ?? backup.identities.first.flatMap({ identityMap[$0.id] }) else { throw BackupError.invalid }
        context.insert(PreferenceImportRecord(payload: try JSONEncoder().encode(backup.preferences), activeIdentityID: active))
        let identities = try backup.identities.map { value in
            guard let id = identityMap[value.id] else { throw BackupError.invalid }
            return Identity(id: id, host: value.host, username: value.username)
        }
        return BackupReplacement(identities: identities, activeIdentityID: active)
    }
    private static func deleteAll<T: PersistentModel>(_ type: T.Type, in context: ModelContext) throws {
        for row in try context.fetch(FetchDescriptor<T>()) { context.delete(row) }
    }
}

struct BackupReplacement {
    let identities: [Identity]
    let activeIdentityID: UUID
}
