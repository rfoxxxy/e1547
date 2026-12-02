import Foundation
import SwiftUI

struct NativeBackup: Codable, Sendable {
    static let formatName = "me.alexsyw.e1547.native-backup"
    static let currentVersion = 1
    var format = formatName
    var version = currentVersion
    var createdAt = Date.now
    var activeIdentityID: UUID?
    var preferences: PortablePreferences
    var identities: [BackupIdentity]
    var follows: [BackupFollow]
    var history: [BackupHistory]
    var tasks: [BackupTask]

    @MainActor func validate() throws {
        guard format == Self.formatName else { throw BackupError.invalid }
        guard version <= Self.currentVersion else { throw BackupError.newerVersion }
        guard version == Self.currentVersion, preferences.valid, !identities.isEmpty else { throw BackupError.invalid }
        let ids = Set(identities.map(\.id))
        guard ids.count == identities.count, activeIdentityID.map(ids.contains) ?? true else { throw BackupError.invalid }
        for identity in identities {
            guard (try? IdentityStore.normalizedHost(identity.host)) == identity.host,
                  identity.username.map({ !$0.isEmpty && !$0.contains(":") && $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines) }) ?? true,
                  identity.pageSize > 0, identity.pageSizeOverride.map({ (1...320).contains($0) }) ?? true else { throw BackupError.invalid }
        }
        var expressions = Set<String>(), followIDs = Set<UUID>()
        for row in follows {
            guard ids.contains(row.identityID), followIDs.insert(row.id).inserted,
                  !row.expression.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  expressions.insert(row.identityID.uuidString + "/" + row.expression).inserted,
                  row.latestPostID.map({ $0 > 0 }) ?? true, row.unseenCount.map({ $0 >= 0 }) ?? true,
                  row.thumbnailPostID.map({ $0 > 0 }) ?? true else { throw BackupError.invalid }
        }
        guard Set(history.map(\.id)).count == history.count, Set(tasks.map(\.id)).count == tasks.count else { throw BackupError.invalid }
        for row in history {
            guard ids.contains(row.identityID), Self.isRelativeContentLink(row.link), row.thumbnailPostIDs.allSatisfy({ $0 > 0 }) else { throw BackupError.invalid }
        }
        for row in tasks {
            guard ids.contains(row.identityID), row.postID > 0, (try? IdentityStore.normalizedHost(row.ownerHost)) == row.ownerHost,
                  identities.first(where: { $0.id == row.identityID })?.host == row.ownerHost else { throw BackupError.invalid }
        }
    }
    static func isRelativeContentLink(_ value: String) -> Bool {
        guard value.hasPrefix("/"), !value.hasPrefix("//"), let url = URLComponents(string: value),
              url.scheme == nil, url.host == nil, url.user == nil, url.password == nil, url.fragment == nil else { return false }
        return ContentLink("https://e926.net" + value) != nil
    }
    @MainActor static func decode(_ data: Data) throws -> Self {
        struct Header: Decodable { let format: String; let version: Int }
        do {
            let header = try JSONDecoder().decode(Header.self, from: data)
            guard header.format == formatName else { throw BackupError.invalid }
            guard header.version <= currentVersion else { throw BackupError.newerVersion }
            let result = try JSONDecoder().decode(Self.self, from: data)
            try result.validate(); return result
        } catch let error as BackupError { throw error }
        catch { throw BackupError.invalid }
    }
    func encoded() throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}
struct BackupIdentity: Codable, Sendable {
    let id: UUID
    let host: String
    let username: String?
    let createdAt: Date
    let homeQuery: String
    let blacklist: String
    let blacklistIsLocal: Bool
    let pageSize: Int
    let pageSizeOverride: Int?
    let historyRecording: Bool
    let historyTrim: Bool
}
struct BackupFollow: Codable, Sendable {
    let id: UUID
    let identityID: UUID
    let expression: String
    let title: String?
    let alias: String?
    let kind: SavedExpression.Kind
    let latestPostID: Int64?
    let unseenCount: Int?
    let thumbnailPostID: Int64?
    let updatedAt: Date?
    let createdAt: Date
}
struct BackupHistory: Codable, Sendable {
    let id: UUID
    let identityID: UUID
    let visitedAt: Date
    let link: String
    let category: HistoryRequest.Category
    let type: HistoryRequest.Kind
    let title: String?
    let subtitle: String?
    let thumbnailPostIDs: [Int64]
}
struct BackupTask: Codable, Sendable {
    let id: UUID
    let identityID: UUID
    let ownerHost: String
    let ownerUsername: String?
    let postID: Int64
    let action: NativeTaskAction
    let status: NativeTaskStatus
    let filename: String
    let fileExtension: String
    let upvote: Bool
    let createdAt: Date
    let finishedAt: Date?
    let error: NativeTaskError?
}
enum BackupError: Error, Equatable {
    case invalid, newerVersion, storage, photosSaving, cancelled
    var message: LocalizedStringKey {
        switch self {
        case .invalid: "backup.invalid"
        case .newerVersion: "backup.newerVersion"
        case .storage: "backup.storageError"
        case .photosSaving: "backup.photosSaving"
        case .cancelled: "backup.cancelled"
        }
    }
}
