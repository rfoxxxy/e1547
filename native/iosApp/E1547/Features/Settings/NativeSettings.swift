import Foundation
import SwiftData

/// User-selected page sizes survive ordinary server profile refreshes.
@Model final class PageSizeOverrideRecord {
    @Attribute(.unique) var identityID: UUID
    var pageSize: Int
    init(identityID: UUID, pageSize: Int) { self.identityID = identityID; self.pageSize = pageSize }
}
/// Durable preference projection. Restore commits it with the data, and later
/// native preference writes update it before publishing through UserDefaults.
/// Keep it across launches: UserDefaults persistence is asynchronous.
@Model final class PreferenceImportRecord {
    @Attribute(.unique) var id: String
    var payload: Data
    var activeIdentityID: UUID?
    init(payload: Data, activeIdentityID: UUID? = nil) { id = "pending"; self.payload = payload; self.activeIdentityID = activeIdentityID }
}
@Model final class RestoredPermissionRecord {
    @Attribute(.unique) var identityID: UUID
    var notifications: Bool
    init(identityID: UUID) { self.identityID = identityID; notifications = true }
}
enum NativeSchemaV8: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(8, 0, 0) }
    static var models: [any PersistentModel.Type] { NativeSchemaV7.models + [PageSizeOverrideRecord.self, PreferenceImportRecord.self, RestoredPermissionRecord.self] }
}

struct PortablePreferences: Codable, Sendable, Equatable {
    var theme: String = "system"
    var bottomSearchBar = true
    var layout: String = "grid"
    var tileWidth: Double = 140
    var showPostInfo = true
    var upvoteFavorites = false
    var unseenFollows = false
    var muted = true
    var qualityHeight = 0
    var betaReleases = false
    var verboseLogs = false
    var developerOptions = false
    @MainActor init(defaults: UserDefaults) {
        theme = defaults.string(forKey: "appearance.theme") ?? theme
        if defaults.object(forKey: "search.bottomBar") != nil { bottomSearchBar = defaults.bool(forKey: "search.bottomBar") }
        layout = defaults.string(forKey: "posts.layout") ?? layout
        if defaults.object(forKey: "posts.tileWidth") != nil { tileWidth = defaults.double(forKey: "posts.tileWidth") }
        if defaults.object(forKey: "posts.showInfo") != nil { showPostInfo = defaults.bool(forKey: "posts.showInfo") }
        upvoteFavorites = defaults.bool(forKey: "posts.upvoteFavorites")
        unseenFollows = defaults.bool(forKey: "follows.unseenOnly")
        if defaults.object(forKey: "media.muted") != nil { muted = defaults.bool(forKey: "media.muted") }
        qualityHeight = defaults.integer(forKey: "media.quality.height")
        betaReleases = defaults.bool(forKey: "updates.beta")
        verboseLogs = defaults.bool(forKey: "diagnostics.verbose")
        developerOptions = defaults.bool(forKey: "developer.enabled")
    }
    private enum CodingKeys: String, CodingKey {
        case theme, bottomSearchBar, layout, tileWidth, showPostInfo, upvoteFavorites, unseenFollows
        case muted, qualityHeight, betaReleases, verboseLogs, developerOptions
    }
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        theme = try values.decode(String.self, forKey: .theme)
        // Existing backups and durable projections predate this setting. Only
        // absence means the default; a present non-boolean value is invalid.
        bottomSearchBar = values.contains(.bottomSearchBar) ? try values.decode(Bool.self, forKey: .bottomSearchBar) : true
        layout = try values.decode(String.self, forKey: .layout)
        tileWidth = try values.decode(Double.self, forKey: .tileWidth)
        showPostInfo = try values.decode(Bool.self, forKey: .showPostInfo)
        upvoteFavorites = try values.decode(Bool.self, forKey: .upvoteFavorites)
        unseenFollows = try values.decode(Bool.self, forKey: .unseenFollows)
        muted = try values.decode(Bool.self, forKey: .muted)
        qualityHeight = try values.decode(Int.self, forKey: .qualityHeight)
        betaReleases = try values.decode(Bool.self, forKey: .betaReleases)
        verboseLogs = try values.decode(Bool.self, forKey: .verboseLogs)
        developerOptions = try values.decode(Bool.self, forKey: .developerOptions)
    }
    var valid: Bool {
        ["system", "light", "dark", "amoled", "blue"].contains(theme) && ["grid", "masonry", "comic", "timeline"].contains(layout) &&
        tileWidth.isFinite && (80...240).contains(tileWidth) && qualityHeight >= 0
    }
    @MainActor func apply(to defaults: UserDefaults) {
        defaults.set(theme, forKey: "appearance.theme"); defaults.set(layout, forKey: "posts.layout")
        defaults.set(bottomSearchBar, forKey: "search.bottomBar")
        defaults.set(tileWidth, forKey: "posts.tileWidth"); defaults.set(showPostInfo, forKey: "posts.showInfo")
        defaults.set(upvoteFavorites, forKey: "posts.upvoteFavorites"); defaults.set(unseenFollows, forKey: "follows.unseenOnly")
        defaults.set(muted, forKey: "media.muted"); defaults.set(qualityHeight, forKey: "media.quality.height")
        defaults.set(betaReleases, forKey: "updates.beta"); defaults.set(verboseLogs, forKey: "diagnostics.verbose")
        defaults.set(developerOptions, forKey: "developer.enabled")
    }
    @MainActor static func applyPending(in container: ModelContainer, defaults: UserDefaults) throws {
        let context = ModelContext(container)
        for row in try context.fetch(FetchDescriptor<PreferenceImportRecord>()) {
            let value = try JSONDecoder().decode(Self.self, from: row.payload)
            guard value.valid else { throw NativeAPIError.storage }
            value.apply(to: defaults)
            if let id = row.activeIdentityID { defaults.set(id.uuidString, forKey: "identity.active") }
        }
    }
}
