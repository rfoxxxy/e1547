import Foundation
import SwiftUI

struct ReportTarget: Hashable, Sendable {
    enum Kind: String, Sendable { case post, comment, reply, user }
    let kind: Kind
    let id: Int64
    var ticketType: String { kind == .reply ? "forum" : kind.rawValue }
}
enum PostReportCategory: Int, CaseIterable, Identifiable {
    case tagging = 1, note, description, source, file, rating
    var id: Int { rawValue }
    var key: String { switch self { case .tagging: "tagging"; case .note: "note"; case .description: "description"; case .source: "source"; case .file: "file"; case .rating: "rating" } }
    var title: LocalizedStringKey { LocalizedStringKey("report.category." + key) }
    var explanation: LocalizedStringKey { LocalizedStringKey("report.category." + key + ".help") }
}
enum DeletionFlagReason: String, CaseIterable, Identifiable {
    case uploadingGuidelines = "uploading_guidelines", youngHuman = "young_human", dnpArtist = "dnp_artist", payContent = "pay_content"
    case trace, previouslyDeleted = "previously_deleted", realPorn = "real_porn", corrupt, inferior
    var id: String { rawValue }
    var title: LocalizedStringKey { LocalizedStringKey("flag.reason." + rawValue) }
    var explanation: LocalizedStringKey { LocalizedStringKey("flag.reason." + rawValue + ".help") }
    var requiresParent: Bool { self == .inferior }
}
