import Foundation
import SwiftData

/// A derived, disposable row projection. The reference shows a 400-unit excerpt;
/// Unicode scalars keep this budget bounded even for one enormous combining or
/// ZWJ grapheme, while the original stored text remains intact.
struct HistoryPreview: Codable, Sendable, Equatable {
    static let namespace = "history.preview.v1"
    static let textBudget = 400
    let title: String?
    let link: String
    let subtitle: String?
    let hasDescription: Bool
    let thumbnailPostIDs: [Int64]
    init(request: HistoryRequest) {
        title = request.title.map(Self.excerpt)
        link = Self.excerpt(request.link)
        subtitle = request.subtitle.map(Self.plainDescription)
        hasDescription = request.subtitle != nil
        thumbnailPostIDs = Array(request.thumbnailPostIDs.prefix(4))
    }
    static func excerpt(_ value: String) -> String {
        let beginning = String(value.unicodeScalars.prefix(textBudget + 1))
        guard beginning.unicodeScalars.count > textBudget else { return beginning }
        return String(beginning.unicodeScalars.prefix(textBudget)) + "…"
    }
    private static func plainDescription(_ value: String) -> String {
        var bounded = excerpt(value)
        // A clipped opening spoiler/section may no longer have its closing tag.
        // Do not let such a truncated preview expose its concealed content.
        if let hidden = bounded.range(of: #"\[(?:spoilers?|section)(?:[,=\]])"#, options: [.regularExpression, .caseInsensitive]) {
            bounded = String(bounded[..<hidden.lowerBound]) + "…"
        }
        let nodes = DTextParser.parse(bounded).children
        return excerpt(nodes.map(plain).joined(separator: "\n"))
    }
    private static func plain(_ node: DTextNode) -> String {
        switch node.type {
        case "inline_spoiler", "spoiler_block", "section": return "…"
        case "line_break": return "\n"
        case "text", "inline_code", "code_block", "raw_block_text": return node.content
        default:
            let groups = ["children", "items", "rows", "cells"].compactMap { node.collections[$0] }
            let separator = node.type == "list" || node.type.hasPrefix("table") ? "\n" : ""
            return (node.attributes["prefix"] ?? "") + groups.flatMap { $0 }.map(plain).joined(separator: separator)
        }
    }
    var bounded: Bool {
        [title, link, subtitle].compactMap { $0 }.allSatisfy { $0.unicodeScalars.prefix(Self.textBudget + 2).count <= Self.textBudget + 1 }
            && thumbnailPostIDs.count <= 4
    }
    func applying(to item: HistoryItem) -> HistoryItem {
        var value = item
        value.request = HistoryRequest(visitedAt: item.request.visitedAt, link: link, category: item.request.category,
            type: item.request.type, title: title, subtitle: subtitle, thumbnailPostIDs: thumbnailPostIDs)
        value.hasDescription = hasDescription; value.previewLoaded = true
        return value
    }
    static func key(id: UUID, identityID: UUID) -> String { identityID.uuidString + "/" + namespace + "/" + id.uuidString }
}

struct HistoryDescription: Sendable, Equatable {
    let title: String?
    let link: String
    let text: String?
}

@MainActor enum HistoryPreviewCache {
    static func put(_ preview: HistoryPreview, id: UUID, identityID: UUID, in context: ModelContext) throws {
        let key = HistoryPreview.key(id: id, identityID: identityID)
        let payload = String(decoding: try JSONEncoder().encode(preview), as: UTF8.self)
        var descriptor = FetchDescriptor<AccountCacheRecord>(predicate: #Predicate { $0.key == key })
        descriptor.fetchLimit = 1
        if let cached = try context.fetch(descriptor).first { cached.payload = payload; cached.updatedAt = .now }
        else { context.insert(AccountCacheRecord(identityID: identityID, namespace: HistoryPreview.namespace, key: id.uuidString, payload: payload)) }
    }
    static func values(ids: [UUID], identityID: UUID, container: ModelContainer) throws -> [UUID: HistoryPreview] {
        guard !ids.isEmpty else { return [:] }
        return try autoreleasepool {
            let context = ModelContext(container)
            let keys = ids.map { HistoryPreview.key(id: $0, identityID: identityID) }, namespace = HistoryPreview.namespace
            var descriptor = FetchDescriptor<AccountCacheRecord>(predicate: #Predicate { $0.identityID == identityID && $0.namespace == namespace && keys.contains($0.key) })
            descriptor.propertiesToFetch = [\.key, \.payload]
            let records = try context.fetch(descriptor)
            let byKey = Dictionary(uniqueKeysWithValues: records.compactMap { row -> (String, HistoryPreview)? in
                guard let preview = try? JSONDecoder().decode(HistoryPreview.self, from: Data(row.payload.utf8)), preview.bounded else { return nil }
                return (row.key, preview)
            })
            return Dictionary(uniqueKeysWithValues: ids.compactMap { id in byKey[HistoryPreview.key(id: id, identityID: identityID)].map { (id, $0) } })
        }
    }
    static func remove(ids: Set<UUID>?, identityID: UUID, in context: ModelContext) throws {
        let namespace = HistoryPreview.namespace
        let keys = ids.map { $0.map { HistoryPreview.key(id: $0, identityID: identityID) } } ?? []
        let all = ids == nil
        var descriptor = FetchDescriptor<AccountCacheRecord>(predicate: #Predicate { $0.identityID == identityID && $0.namespace == namespace && (all || keys.contains($0.key)) })
        descriptor.propertiesToFetch = [\.key]
        for row in try context.fetch(descriptor) { context.delete(row) }
    }
}
