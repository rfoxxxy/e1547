import Foundation
import SwiftData

@MainActor final class HistoryRepository {
    let store: IdentityStore
    private var trimTasks: [UUID: Task<Void, Never>] = [:]
    init(store: IdentityStore) { self.store = store }
    func preferences(for id: UUID) throws -> HistoryPreferences {
        let context = ModelContext(store.persistence)
        let value = try context.fetch(FetchDescriptor<HistoryPreferencesRecord>(predicate: #Predicate { $0.identityID == id })).first
        return HistoryPreferences(recording: value?.recording ?? true, trim: value?.trim ?? false)
    }
    func setPreferences(_ value: HistoryPreferences, for id: UUID) throws {
        guard store.identities.contains(where: { $0.id == id }) else { throw IdentityError.missingIdentity }
        let context = ModelContext(store.persistence)
        let record = try context.fetch(FetchDescriptor<HistoryPreferencesRecord>(predicate: #Predicate { $0.identityID == id })).first ?? HistoryPreferencesRecord(identityID: id)
        record.recording = value.recording; record.trim = value.trim
        context.insert(record); try context.save()
        if !value.trim { trimTasks[id]?.cancel(); trimTasks[id] = nil }
    }
    @discardableResult func add(_ request: HistoryRequest, identityID: UUID, now: Date = .now) throws -> Bool {
        guard store.identities.contains(where: { $0.id == identityID }), try preferences(for: identityID).recording else { return false }
        let context = ModelContext(store.persistence)
        let cutoff = now.addingTimeInterval(-180), link = request.link, title = request.title, subtitle = request.subtitle
        let category = request.category.rawValue, kind = request.type.rawValue
        var duplicate = FetchDescriptor<HistoryRecord>(predicate: #Predicate<HistoryRecord> { row in
            row.identityID == identityID && row.visitedAt > cutoff && row.link == link &&
            row.category == category && row.type == kind && row.title == title && row.subtitle == subtitle
        })
        // Equality is evaluated by the store; recent multi-megabyte bodies are
        // never materialized into a candidate array. Only ordered thumbnails
        // require a native comparison. This processing batch is the normal page.
        duplicate.propertiesToFetch = [\.thumbnails]
        // SwiftData batches cannot merge pending context changes. This fresh
        // context has no writes until the duplicate check has completed.
        duplicate.includePendingChanges = false
        for row in try context.fetch(duplicate, batchSize: 75) where row.thumbnails == request.thumbnails { return false }
        let record = HistoryRecord(identityID: identityID, request: request)
        context.insert(record)
        try HistoryPreviewCache.put(HistoryPreview(request: request), id: record.id, identityID: identityID, in: context)
        try context.save()
        if try preferences(for: identityID).trim, trimTasks[identityID] == nil {
            trimTasks[identityID] = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(60)); try Task.checkCancellation() }
                catch { return }
                guard let self else { return }
                self.trimTasks[identityID] = nil
                if (try? self.preferences(for: identityID).trim) == true { try? self.trim(identityID: identityID) }
            }
        }
        return true
    }
    func page(identityID: UUID, page: Int, size: Int = 75, filter: HistoryFilter = HistoryFilter()) throws -> [HistoryItem] {
        guard page > 0, size > 0 else { return [] }
        let lower = filter.day.map { Calendar.current.startOfDay(for: $0) } ?? .distantPast
        let upper = filter.day.flatMap { Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: $0)) } ?? .distantFuture
        let categories = filter.categories.map(\.rawValue), kinds = filter.types.map(\.rawValue)
        let allCategories = categories.isEmpty, allKinds = kinds.isEmpty
        let title = filter.title, subtitle = filter.subtitle, link = filter.link
        let anyTitle = title.isEmpty, anySubtitle = subtitle.isEmpty, anyLink = link.isEmpty
        // iOS 18 expressions keep the compiler's predicate trees small while
        // evaluating every independent full-text constraint in the store.
        let titleMatches = #Expression<HistoryRecord, Bool> { row in anyTitle || (row.title?.localizedStandardContains(title) ?? false) }
        let subtitleMatches = #Expression<HistoryRecord, Bool> { row in anySubtitle || (row.subtitle?.localizedStandardContains(subtitle) ?? false) }
        let linkMatches = #Expression<HistoryRecord, Bool> { row in anyLink || row.link.localizedStandardContains(link) }
        let kindsMatch = #Expression<HistoryRecord, Bool> { row in
            (allCategories || categories.contains(row.category)) && (allKinds || kinds.contains(row.type))
        }
        let predicate = #Predicate<HistoryRecord> { row in
            row.identityID == identityID && row.visitedAt >= lower && row.visitedAt < upper &&
            kindsMatch.evaluate(row) && titleMatches.evaluate(row) && subtitleMatches.evaluate(row) && linkMatches.evaluate(row)
        }
        var descriptor = FetchDescriptor<HistoryRecord>(predicate: predicate, sortBy: [SortDescriptor(\.visitedAt, order: .reverse)])
        descriptor.propertiesToFetch = [\.id, \.visitedAt, \.category, \.type]
        let (offset, overflow) = (page - 1).multipliedReportingOverflow(by: size)
        guard !overflow else { throw NativeAPIError.validation }
        descriptor.fetchLimit = size; descriptor.fetchOffset = offset
        return try projected(metadata(descriptor, identityID: identityID), identityID: identityID)
    }
    /// Only a visible uncached row hydrates one original record. Separate context
    /// lifetime prevents retained page models from holding its full text buffer.
    func preview(id: UUID, identityID: UUID) throws -> HistoryPreview? {
        if let existing = try HistoryPreviewCache.values(ids: [id], identityID: identityID, container: store.persistence)[id] { return existing }
        return try autoreleasepool {
            let context = ModelContext(store.persistence)
            var descriptor = exact(id: id, identityID: identityID)
            descriptor.propertiesToFetch = [\.link, \.title, \.subtitle, \.thumbnailPostIDs]
            guard let row = try context.fetch(descriptor).first else { return nil }
            let request = HistoryRequest(link: row.link, category: .items, type: .posts, title: row.title, subtitle: row.subtitle, thumbnailPostIDs: row.thumbnailPostIDs)
            let value = HistoryPreview(request: request)
            try HistoryPreviewCache.put(value, id: id, identityID: identityID, in: context)
            try context.save(); return value
        }
    }
    func description(id: UUID, identityID: UUID) throws -> HistoryDescription? {
        try autoreleasepool {
            let context = ModelContext(store.persistence)
            var descriptor = exact(id: id, identityID: identityID)
            descriptor.propertiesToFetch = [\.title, \.link, \.subtitle]
            guard let row = try context.fetch(descriptor).first else { return nil }
            return HistoryDescription(title: row.title, link: row.link, text: row.subtitle)
        }
    }
    func link(id: UUID, identityID: UUID) throws -> String? {
        let context = ModelContext(store.persistence)
        var descriptor = exact(id: id, identityID: identityID); descriptor.propertiesToFetch = [\.link]
        return try context.fetch(descriptor).first?.link
    }
    func remove(ids: Set<UUID>?, identityID: UUID) throws {
        let context = ModelContext(store.persistence)
        var descriptor = FetchDescriptor<HistoryRecord>(predicate: #Predicate { $0.identityID == identityID })
        descriptor.propertiesToFetch = [\.id]
        for row in try context.fetch(descriptor) where ids == nil || ids?.contains(row.id) == true { context.delete(row) }
        try HistoryPreviewCache.remove(ids: ids, identityID: identityID, in: context)
        try context.save()
    }
    func trim(identityID: UUID, now: Date = .now) throws {
        let context = ModelContext(store.persistence), cutoff = now.addingTimeInterval(-90 * 24 * 3600)
        var descriptor = FetchDescriptor<HistoryRecord>(predicate: #Predicate { $0.identityID == identityID }, sortBy: [SortDescriptor(\.visitedAt, order: .reverse)])
        descriptor.propertiesToFetch = [\.id, \.visitedAt]
        var removed = Set<UUID>()
        for (index, row) in try context.fetch(descriptor).enumerated() where index >= 5000 || row.visitedAt <= cutoff {
            removed.insert(row.id); context.delete(row)
        }
        try HistoryPreviewCache.remove(ids: removed, identityID: identityID, in: context)
        try context.save()
    }
    func cancel() { for task in trimTasks.values { task.cancel() }; trimTasks = [:] }
    private func exact(id: UUID, identityID: UUID) -> FetchDescriptor<HistoryRecord> {
        var value = FetchDescriptor<HistoryRecord>(predicate: #Predicate { $0.id == id && $0.identityID == identityID })
        value.fetchLimit = 1; return value
    }
    private func metadata(_ descriptor: FetchDescriptor<HistoryRecord>, identityID: UUID) throws -> [HistoryItem] {
        try autoreleasepool {
            let context = ModelContext(store.persistence)
            return try context.fetch(descriptor).map { row in
                HistoryItem(id: row.id, identityID: identityID,
                    request: HistoryRequest(visitedAt: row.visitedAt, link: "", category: HistoryRequest.Category(rawValue: row.category) ?? .items,
                        type: HistoryRequest.Kind(rawValue: row.type) ?? .posts), previewLoaded: false)
            }
        }
    }
    private func projected(_ rows: [HistoryItem], identityID: UUID) throws -> [HistoryItem] {
        let cache = try HistoryPreviewCache.values(ids: rows.map(\.id), identityID: identityID, container: store.persistence)
        return rows.map { cache[$0.id]?.applying(to: $0) ?? $0 }
    }
}
