import Foundation
import SwiftData

@MainActor final class FollowRepository {
    let store: IdentityStore
    init(store: IdentityStore) { self.store = store }
    func all(for identityID: UUID) throws -> [SavedExpression] { try store.savedExpressions(for: identityID) }
    func forceReset(for identityID: UUID) throws {
        let context = ModelContext(store.persistence)
        let records = try context.fetch(FetchDescriptor<SavedExpressionRecord>(predicate: #Predicate { $0.identityID == identityID }))
        for record in records where record.kind != SavedExpression.Kind.bookmark.rawValue { record.updatedAt = nil }
        try context.save()
    }
    func current(id: UUID, identityID: UUID) throws -> SavedExpression? {
        let context = ModelContext(store.persistence)
        guard let record = try context.fetch(FetchDescriptor<SavedExpressionRecord>(predicate: #Predicate { $0.id == id && $0.identityID == identityID })).first else { return nil }
        return try Self.value(record, in: context)
    }
    func apply(snapshot: SavedExpression, posts: [Post], alias: String?, aliasChanged: Bool, pool: NativePool?, missingPool: Bool, now: Date, queueNotification: Bool = false) throws -> FollowSyncEvent? {
        let context = ModelContext(store.persistence)
        let id = snapshot.id, identityID = snapshot.identityID
        guard store.identities.contains(where: { $0.id == identityID }),
              let record = try context.fetch(FetchDescriptor<SavedExpressionRecord>(predicate: #Predicate { $0.id == id && $0.identityID == identityID })).first,
              record.expression == snapshot.expression, record.kind == snapshot.kind.rawValue else { return nil }
        let before = try Self.value(record, in: context)
        // Re-read current state after HTTP: a foreground visit may already have
        // advanced latest or cleared unseen while this request was in flight.
        let update = FollowLogic.updated(before, posts: posts, now: now)
        record.latestPostID = update.latest; record.unseenCount = update.unseen
        record.thumbnail = update.thumbnail; record.updatedAt = update.updatedAt
        if let post = update.thumbnailPost { try FollowThumbnailStorage.update(record: record, post: post, in: context) }
        if aliasChanged { record.alias = alias }
        if let pool { record.title = pool.name.replacingOccurrences(of: "_", with: " "); if !pool.active { record.kind = SavedExpression.Kind.bookmark.rawValue } }
        if missingPool { record.kind = SavedExpression.Kind.bookmark.rawValue }
        let event = FollowSyncEvent(before: before, after: try Self.value(record, in: context), thumbnailPost: update.thumbnailPost)
        if record.kind != SavedExpression.Kind.notify.rawValue { try FollowNotificationOutbox.remove(followID: id, identityID: identityID, in: context) }
        if queueNotification, let owner = store.identities.first(where: { $0.id == identityID }) { try FollowNotificationOutbox.enqueue(event, owner: owner, in: context) }
        try context.save()
        return event
    }
    func setAlias(_ alias: String?, snapshot: SavedExpression) throws {
        let context = ModelContext(store.persistence)
        let id = snapshot.id, identityID = snapshot.identityID
        guard let record = try context.fetch(FetchDescriptor<SavedExpressionRecord>(predicate: #Predicate { $0.id == id && $0.identityID == identityID })).first,
              record.expression == snapshot.expression else { return }
        record.alias = alias
        try context.save()
    }
    @discardableResult func markRead(expression: String, posts: [Post], pool: NativePool?, identityID: UUID) throws -> [UUID] {
        let context = ModelContext(store.persistence)
        let records = try context.fetch(FetchDescriptor<SavedExpressionRecord>(predicate: #Predicate { $0.identityID == identityID }))
            .filter { SavedExpression.sameText($0.expression, expression) }
        let latest = posts.max { $0.id < $1.id }
        let rules = try store.preferences(for: identityID).blacklist.components(separatedBy: .newlines)
        let thumbnailPost = posts.sorted { $0.id > $1.id }.first {
            !$0.isDeleted && ($0.sampleURL ?? $0.previewURL) != nil && BlacklistMatcher.deniers(for: $0, rules: rules).isEmpty
        }
        for record in records {
            record.unseenCount = 0
            try FollowNotificationOutbox.remove(followID: record.id, identityID: identityID, in: context)
            if let latest {
                record.latestPostID = max(record.latestPostID ?? latest.id, latest.id)
            }
            if let thumbnailPost {
                record.thumbnail = (thumbnailPost.sampleURL ?? thumbnailPost.previewURL)?.absoluteString
                try FollowThumbnailStorage.update(record: record, post: thumbnailPost, in: context)
            }
            if record.updatedAt.map({ Date.now.timeIntervalSince($0) > 600 }) ?? true { record.updatedAt = .now }
            if let pool { record.title = pool.name.replacingOccurrences(of: "_", with: " ") }
        }
        try context.save()
        return records.map(\.id)
    }
    /// Follows an expression, or updates the follow its text already resolves to.
    func add(_ expression: String, title: String?, kind: SavedExpression.Kind, identityID: UUID) throws {
        let text = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        // Resolve once, so the type and title land on the same follow.
        if let existing = SavedExpression.lookup(text, in: try all(for: identityID), text: \.expression) {
            // An existing case variant keeps its text, so its progress is not reset.
            try update(id: existing.id, identityID: identityID, expression: existing.expression, title: title, kind: kind)
        } else {
            try store.setSavedExpression(text, kind: kind, for: identityID)
            if let added = try all(for: identityID).first(where: { $0.expression == text }) {
                try update(id: added.id, identityID: identityID, expression: text, title: title, kind: kind)
            }
        }
    }
    func update(id: UUID, identityID: UUID, expression: String, title: String?, kind: SavedExpression.Kind) throws {
        let context = ModelContext(store.persistence)
        guard let record = try context.fetch(FetchDescriptor<SavedExpressionRecord>(predicate: #Predicate { $0.id == id && $0.identityID == identityID })).first else { return }
        let text = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw NativeAPIError.validation }
        let key = identityID.uuidString + "/" + text
        if record.expression != text {
            // Only a rename can collide. Case variants saved before lookups ignored
            // case keep their own text, so their title and type stay editable.
            let others = try context.fetch(FetchDescriptor<SavedExpressionRecord>(predicate: #Predicate { $0.identityID == identityID }))
            if others.contains(where: { $0.id != id && SavedExpression.sameText($0.expression, text) }) { throw NativeAPIError.validation }
            record.expression = text; record.key = key; record.latestPostID = nil
            record.unseenCount = nil; record.thumbnail = nil; record.alias = nil; record.updatedAt = nil
            try FollowThumbnailStorage.remove(followID: record.id, in: context)
            try FollowNotificationOutbox.remove(followID: record.id, identityID: identityID, in: context)
        }
        record.title = title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        record.kind = kind.rawValue
        if kind != .notify { try FollowNotificationOutbox.remove(followID: record.id, identityID: identityID, in: context) }
        try context.save()
    }
    func remove(ids: Set<UUID>, identityID: UUID) throws {
        let context = ModelContext(store.persistence)
        let records = try context.fetch(FetchDescriptor<SavedExpressionRecord>(predicate: #Predicate { $0.identityID == identityID }))
        for record in records where ids.contains(record.id) {
            try FollowThumbnailStorage.remove(followID: record.id, in: context)
            try FollowNotificationOutbox.remove(followID: record.id, identityID: identityID, in: context)
            context.delete(record)
        }
        try context.save()
    }
    func setKind(_ kind: SavedExpression.Kind, ids: Set<UUID>, identityID: UUID) throws {
        let context = ModelContext(store.persistence)
        let records = try context.fetch(FetchDescriptor<SavedExpressionRecord>(predicate: #Predicate { $0.identityID == identityID }))
        for record in records where ids.contains(record.id) {
            record.kind = kind.rawValue
            if kind != .notify { try FollowNotificationOutbox.remove(followID: record.id, identityID: identityID, in: context) }
        }
        try context.save()
    }
    func markRead(ids: Set<UUID>, identityID: UUID) throws {
        let context = ModelContext(store.persistence)
        let records = try context.fetch(FetchDescriptor<SavedExpressionRecord>(predicate: #Predicate { $0.identityID == identityID }))
        for record in records where ids.contains(record.id) {
            record.unseenCount = 0
            try FollowNotificationOutbox.remove(followID: record.id, identityID: identityID, in: context)
        }
        try context.save()
    }
    func replaceGroups(_ groups: [SavedExpression.Kind: String], identityID: UUID) throws {
        guard store.identities.contains(where: { $0.id == identityID }) else { throw IdentityError.missingIdentity }
        var desired: [String: SavedExpression.Kind] = [:]
        var ordered: [String] = []
        for kind in [SavedExpression.Kind.notify, .update, .bookmark] {
            let text = groups[kind] ?? ""
            for line in text.components(separatedBy: .newlines) {
                let expression = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !expression.isEmpty else { continue }
                if let previous = desired[expression], previous != kind { throw NativeAPIError.validation }
                if desired[expression] == nil { ordered.append(expression) }
                desired[expression] = kind
            }
        }
        let context = ModelContext(store.persistence)
        let records = try context.fetch(FetchDescriptor<SavedExpressionRecord>(predicate: #Predicate { $0.identityID == identityID }))
        for record in records {
            if let kind = desired.removeValue(forKey: record.expression) {
                record.kind = kind.rawValue
                if kind != .notify { try FollowNotificationOutbox.remove(followID: record.id, identityID: identityID, in: context) }
            } else {
                try FollowThumbnailStorage.remove(followID: record.id, in: context)
                try FollowNotificationOutbox.remove(followID: record.id, identityID: identityID, in: context)
                context.delete(record)
            }
        }
        for expression in ordered {
            if let kind = desired[expression] { context.insert(SavedExpressionRecord(identityID: identityID, expression: expression, kind: kind)) }
        }
        try context.save()
    }
    private static func value(_ record: SavedExpressionRecord, in context: ModelContext) throws -> SavedExpression {
        let id = record.id, identityID = record.identityID
        let thumbnail = try context.fetch(FetchDescriptor<FollowThumbnailRecord>(predicate: #Predicate { $0.followID == id && $0.identityID == identityID })).first
        return SavedExpression(id: record.id, identityID: record.identityID, expression: record.expression, title: record.title, alias: record.alias,
                        kind: SavedExpression.Kind(rawValue: record.kind) ?? .update, latestPostID: record.latestPostID,
                        unseenCount: record.unseenCount, thumbnail: record.thumbnail, updatedAt: record.updatedAt,
                        thumbnailPostID: thumbnail.flatMap { $0.url == record.thumbnail ? $0.postID : nil })
    }
}
