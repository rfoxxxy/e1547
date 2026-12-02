import Foundation
import Observation
import OSLog

@MainActor @Observable final class AccountSession {
    nonisolated static let userAgent = "e1547-native/0.1 (iOS; me.alexsyw.e1547)"
    enum State: Equatable { case idle, loading, ready, challenge, failed(NativeAPIError) }
    private(set) var generation = UUID()
    private(set) var identity: Identity?
    private(set) var state: State = .idle
    private(set) var profile: AccountProfile?
    private(set) var avatarURL: URL?
    private(set) var preferences = AccountPreferences()
    private(set) var api: NativeAPI?
    private(set) var effectiveUserAgent = AccountSession.userAgent
    private(set) var cookieHeader: String?
    private(set) var mediaCache: MediaCacheService?
    private(set) var savedExpressions: [SavedExpression] = []
    private(set) var isUpdatingBlacklist = false
    private let store: IdentityStore
    var identityStore: IdentityStore { store }
    private var task: Task<Void, Never>?
    private weak var activePlayback: MediaPlaybackSession?
    private let logger = Logger(subsystem: "me.alexsyw.e1547", category: "account")

    init(store: IdentityStore) { self.store = store }

    func activate(_ identity: Identity, refreshImmediately: Bool = true) {
        task?.cancel(); api?.close(); mediaCache?.cancelDownloads()
        activePlayback?.stop(); activePlayback = nil
        generation = UUID(); self.identity = identity
        profile = nil; avatarURL = nil; state = .idle; cookieHeader = nil; effectiveUserAgent = Self.userAgent
        preferences = AccountPreferences(); savedExpressions = []; isUpdatingBlacklist = false
        do {
            preferences = try store.preferences(for: identity.id)
            savedExpressions = try store.savedExpressions(for: identity.id)
            let secrets = try store.secrets(for: identity.id)
            if identity.username != nil, (secrets.apiKey ?? "").isEmpty { state = .failed(.authentication); api = nil; mediaCache = nil; return }
            cookieHeader = secrets.cookieHeader(host: URL(string: identity.host)?.host ?? "")
            effectiveUserAgent = secrets.headers.first { $0.key.lowercased() == "user-agent" }?.value ?? Self.userAgent
            api = NativeAPI(identity: identity, secrets: secrets)
            mediaCache = MediaCacheService(identity: identity, secrets: secrets)
        }
        catch { api = nil; mediaCache = nil; state = .failed(.storage); return }
        logger.info("session_activated generation=\(self.generation.uuidString, privacy: .public)")
        store.recordDiagnostic(source: "session", event: "session.activated", attributes: ["identityID": .string(identity.id.uuidString)])
        if refreshImmediately { refresh() }
    }

    func invalidateForDataReplacement() {
        task?.cancel(); task = nil; api?.close(); api = nil; mediaCache?.cancelDownloads(); mediaCache = nil
        activePlayback?.stop(); activePlayback = nil; generation = UUID(); state = .idle
        // Keep the logical owner until commit so a restore error remains on its presented screen.
        profile = nil; avatarURL = nil; preferences = AccountPreferences(); savedExpressions = []; cookieHeader = nil; effectiveUserAgent = Self.userAgent
    }

    func refresh() {
        guard let identity, let api, !isUpdatingBlacklist else { return }
        task?.cancel()
        let generation = generation
        state = .loading
        task = Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await api.status()
                try Task.checkCancellation()
                guard self.generation == generation else { return }
                if let username = identity.username {
                    let profile = try await api.account(username: username)
                    try Task.checkCancellation()
                    guard self.generation == generation else { return }
                    do {
                        try self.store.apply(profile, to: identity.id)
                        self.preferences = try self.store.preferences(for: identity.id)
                    } catch { throw NativeAPIError.storage }
                    self.profile = profile
                    if let avatarID = profile.avatarID {
                        // Avatar metadata belongs to the active identity, just like the profile.
                        let avatar = try? await api.post(id: avatarID)
                        try Task.checkCancellation()
                        guard self.generation == generation else { return }
                        self.avatarURL = avatar.flatMap { Self.avatarURL(post: $0, profile: profile) }
                    }
                }
                self.state = .ready
                self.store.recordDiagnostic(source: "session", event: "session.ready", attributes: ["identityID": .string(identity.id.uuidString)])
                self.logger.info("session_ready generation=\(generation.uuidString, privacy: .public)")
            } catch is CancellationError { }
            catch {
                guard self.generation == generation, !Task.isCancelled else { return }
                let failure = error as? NativeAPIError ?? .transport
                if failure == .challenge {
                    self.requireChallenge()
                } else { self.state = .failed(failure) }
                // Never interpolate request URLs, names, headers or response bodies.
                self.store.recordDiagnostic(.warning, source: "session", event: "session.failed", attributes: ["identityID": .string(identity.id.uuidString)])
                self.logger.notice("session_failed generation=\(generation.uuidString, privacy: .public)")
            }
        }
    }

    func isBlocked(_ expression: String) -> Bool {
        preferences.blacklist.components(separatedBy: .newlines).contains { $0.trimmingCharacters(in: .whitespaces) == expression }
    }
    func setBlocked(_ expression: String, blocked: Bool) async throws {
        var lines = preferences.blacklist.components(separatedBy: .newlines).filter { $0.trimmingCharacters(in: .whitespaces) != expression }
        if blocked { lines.append(expression) }
        try saveLocalBlacklist(lines.filter { !$0.isEmpty }.joined(separator: "\n"))
    }
    func updateBlacklist(_ value: String) async throws {
        guard let identity, let username = identity.username, let api, state == .ready, !isUpdatingBlacklist else { throw NativeAPIError.validation }
        let generation = generation
        isUpdatingBlacklist = true
        defer { if self.generation == generation { isUpdatingBlacklist = false } }
        // Keep the confirmed local rules until the explicit remote write succeeds.
        // Failures and cancellation leave both the saved rules and draft intact.
        try await api.updateBlacklist(username: username, value: value)
        try Task.checkCancellation()
        guard self.generation == generation else { throw CancellationError() }
        try store.saveBlacklist(value, for: identity.id, localOverride: false)
        preferences.blacklist = value
        if let profile {
            self.profile = AccountProfile(id: profile.id, name: profile.name, avatarID: profile.avatarID,
                hasCroppedAvatar: profile.hasCroppedAvatar, blacklist: value, pageSize: profile.pageSize, level: profile.level, levelName: profile.levelName)
        }
    }
    func setSavedExpression(_ expression: String, kind: SavedExpression.Kind?) throws {
        guard let identity else { throw IdentityError.missingIdentity }
        try store.setSavedExpression(expression, kind: kind, for: identity.id)
        savedExpressions = try store.savedExpressions(for: identity.id)
    }

    func reloadLocalState() {
        guard let identity else { return }
        do {
            preferences = try store.preferences(for: identity.id)
            savedExpressions = try store.savedExpressions(for: identity.id)
        } catch { logger.error("local_state_reload_failed") }
    }

    func saveLocalBlacklist(_ value: String) throws {
        guard let identity else { throw IdentityError.missingIdentity }
        try store.saveBlacklist(value, for: identity.id)
        preferences.blacklist = value
    }

    func pullBlacklist() async throws {
        guard state == .ready, let identity, let username = identity.username, let api else { throw NativeAPIError.authentication }
        let generation = generation
        let profile = try await api.account(username: username)
        try Task.checkCancellation()
        guard generation == self.generation else { throw CancellationError() }
        try store.apply(profile, to: identity.id, replaceBlacklist: true)
        self.profile = profile; reloadLocalState()
    }

    func saveHomeQuery(_ query: String) throws {
        guard let identity else { throw IdentityError.missingIdentity }
        do {
            try store.saveHomeQuery(query, for: identity.id)
            preferences.homeQuery = query
            logger.debug("home_query_saved identity=\(identity.id.uuidString, privacy: .public)")
        } catch {
            logger.error("home_query_save_failed identity=\(identity.id.uuidString, privacy: .public)")
            throw error
        }
    }

    func ownPlayback(_ playback: MediaPlaybackSession) {
        if activePlayback !== playback { activePlayback?.stop(); activePlayback = playback }
    }
    func releasePlayback(_ playback: MediaPlaybackSession) {
        playback.stop()
        if activePlayback === playback { activePlayback = nil }
    }

    func requireChallenge() {
        guard let identity else { return }
        task?.cancel()
        do {
            var secrets = try store.secrets(for: identity.id)
            secrets.clearCloudflareCookies()
            cookieHeader = secrets.cookieHeader(host: URL(string: identity.host)?.host ?? "")
            try store.updateSecrets(secrets, for: identity.id)
        } catch { logger.error("challenge_cookie_cleanup_failed") }
        state = .challenge
    }

    static func avatarURL(post: Post, profile: AccountProfile) -> URL? {
        if profile.hasCroppedAvatar, let reference = post.fileURL ?? post.previewURL,
           let range = reference.absoluteString.range(of: "/data/") {
            return URL(string: String(reference.absoluteString[..<range.lowerBound]) + "/data/avatars/\(profile.id).jpg?t=\(post.id)")
        }
        return post.previewURL ?? post.fileURL
    }

    func acceptCookies(_ cookies: [CloudflareCookie], identityID: UUID, generation: UUID) throws {
        guard self.generation == generation, identity?.id == identityID else { throw CancellationError() }
        var secrets = try store.secrets(for: identityID)
        secrets.cookies = cookies
        try store.updateSecrets(secrets, for: identityID)
        // Cookie recovery replaces transport, not the logical account. Preserve
        // accepted native post state before close clears the old API's store.
        // In-flight writes are intentionally excluded: their outcome is unknown.
        let confirmed = api.map { api in
            api.postMutations.posts.values.filter { !api.postMutations.busy.contains($0.id) }
        } ?? []
        if let identity {
            activate(identity)
            api?.postMutations.ingest(confirmed)
        }
    }
}
