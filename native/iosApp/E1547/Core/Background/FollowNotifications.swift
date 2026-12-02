import Foundation
import Observation
import UserNotifications

struct FollowNotificationIntent: Codable, Equatable, Sendable {
    let identityID: UUID
    let followID: UUID
    let expression: String
    let postID: Int64?
    init(identityID: UUID, followID: UUID, expression: String, postID: Int64?) {
        self.identityID = identityID; self.followID = followID; self.expression = expression; self.postID = postID
    }
    init?(userInfo: [AnyHashable: Any]) {
        guard userInfo["version"] as? Int == 1,
              let identity = (userInfo["identity"] as? String).flatMap(UUID.init(uuidString:)),
              let follow = (userInfo["follow"] as? String).flatMap(UUID.init(uuidString:)),
              let expression = userInfo["expression"] as? String else { return nil }
        self.init(identityID: identity, followID: follow, expression: expression,
                  postID: (userInfo["post"] as? String).flatMap(Int64.init))
    }
    var userInfo: [String: Any] {
        var value: [String: Any] = ["version": 1, "identity": identityID.uuidString, "follow": followID.uuidString, "expression": expression]
        if let postID { value["post"] = String(postID) }
        return value
    }
    var identifier: String { Self.identifier(identityID: identityID, followID: followID) }
    static func identifier(identityID: UUID, followID: UUID) -> String { "follow/\(identityID.uuidString)/\(followID.uuidString)" }
}

@MainActor @Observable final class NotificationInbox {
    static let shared = NotificationInbox(defaults: AppServices.shared.defaults)
    private let defaults: UserDefaults
    private(set) var intent: FollowNotificationIntent?
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        intent = defaults.data(forKey: "navigation.pendingNotification").flatMap { try? JSONDecoder().decode(FollowNotificationIntent.self, from: $0) }
    }
    func receive(_ intent: FollowNotificationIntent) {
        self.intent = intent
        defaults.set(try? JSONEncoder().encode(intent), forKey: "navigation.pendingNotification")
    }
    func clear() { intent = nil; defaults.removeObject(forKey: "navigation.pendingNotification") }
}

@MainActor @Observable final class FollowNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared: FollowNotifications = {
        #if DEBUG
        if DebugUIFixture.active != nil { return FollowNotifications(backend: UIUnavailableNotifications()) }
        #endif
        return FollowNotifications()
    }()
    private(set) var denied = false
    @ObservationIgnored private let backend: any FollowNotificationBackend
    init(backend: any FollowNotificationBackend = SystemFollowNotificationBackend()) { self.backend = backend; super.init() }
    func register() { backend.register(delegate: self) }
    func requestPermission(store: IdentityStore? = nil, identityID: UUID? = nil) async {
        await backend.requestPermission()
        if await authorized(), let store, let identityID { try? store.acceptNotificationConsent(for: identityID) }
    }
    func authorized() async -> Bool {
        let raw = await backend.authorization()
        denied = raw == UNAuthorizationStatus.denied.rawValue
        return [UNAuthorizationStatus.authorized.rawValue, UNAuthorizationStatus.provisional.rawValue, UNAuthorizationStatus.ephemeral.rawValue].contains(raw)
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let intent = FollowNotificationIntent(userInfo: response.notification.request.content.userInfo) else { return }
        await NotificationInbox.shared.receive(intent)
    }
    func remove(identityID: UUID, followIDs: [UUID]) {
        let identifiers = followIDs.map { FollowNotificationIntent.identifier(identityID: identityID, followID: $0) }
        backend.remove(identifiers)
    }
    func reconcile(store: IdentityStore) async {
        let identifiers = await backend.identifiers()
        let valid = Set(store.identities.flatMap { identity in
            ((try? store.savedExpressions(for: identity.id)) ?? []).filter { $0.kind == .notify && ($0.unseenCount ?? 0) > 0 }
                .map { FollowNotificationIntent.identifier(identityID: identity.id, followID: $0.id) }
        })
        let obsolete = identifiers.filter { $0.hasPrefix("follow/") && !valid.contains($0) }
        backend.remove(obsolete)
    }
    func deliver(_ event: FollowSyncEvent, identity: Identity, networkRevision: UUID, store: IdentityStore, context: MediaRequestContext) async throws {
        guard !(try store.requiresNotificationConsent(for: identity.id)), event.before.kind == .notify, event.after.kind == .notify, event.newCount > 0, await authorized() else { return }
        let payload = FollowNotificationIntent(identityID: identity.id, followID: event.after.id,
            expression: event.after.expression, postID: event.newCount == 1 ? event.after.latestPostID : nil)
        func current() throws -> Bool {
            try Task.checkCancellation()
            guard store.identities.contains(identity), store.networkRevision(for: identity.id) == networkRevision,
                  let value = try store.savedExpressions(for: identity.id).first(where: { $0.id == event.after.id }) else { return false }
            return value.kind == .notify && value.expression == event.after.expression && value.latestPostID == event.after.latestPostID && value.unseenCount == event.after.unseenCount
        }
        _ = try await send(payload: payload, title: event.after.displayName, count: event.newCount, thumbnail: event.thumbnailPost,
            store: store, context: context, current: current)
    }
    func drain(identity: Identity, networkRevision: UUID, store: IdentityStore, context: MediaRequestContext) async throws {
        let outbox = FollowNotificationOutbox(store: store), follows = FollowRepository(store: store)
        func check() throws {
            try Task.checkCancellation()
            guard store.identities.contains(identity), store.networkRevision(for: identity.id) == networkRevision else { throw CancellationError() }
        }
        try check()
        guard !(try store.requiresNotificationConsent(for: identity.id)), await authorized() else {
            try check()
            // Denied/undetermined notifications do not accumulate surprise alerts
            // for a later permission change; counters remain the baseline.
            try outbox.discard(identityID: identity.id); return
        }
        let receipts = await backend.receipts()
        try check()
        for pending in try outbox.pending(identityID: identity.id) {
            try check()
            guard pending.owner == identity,
                  let record = try follows.current(id: pending.followID, identityID: identity.id),
                  record.kind == .notify, record.expression == pending.expression, (record.unseenCount ?? 0) >= pending.delta else {
                remove(identityID: identity.id, followIDs: [pending.followID]); try outbox.acknowledge(pending); continue
            }
            if receipts[pending.payload.identifier] == pending.id.uuidString { try outbox.acknowledge(pending); continue }
            func current() throws -> Bool {
                try check()
                guard try outbox.contains(pending), let value = try follows.current(id: pending.followID, identityID: identity.id) else { return false }
                return value.kind == .notify && value.expression == pending.expression && (value.unseenCount ?? 0) >= pending.delta
            }
            let sent = try await send(payload: pending.payload, title: record.displayName, count: pending.delta, thumbnail: pending.thumbnail,
                store: store, context: context, eventID: pending.id, quiet: pending.attempted,
                current: current, willSubmit: { try outbox.markAttempted(pending) })
            if sent { try outbox.acknowledge(pending) }
        }
    }
    private func send(payload: FollowNotificationIntent, title: String, count: Int, thumbnail: Post?, store: IdentityStore,
                      context: MediaRequestContext, eventID: UUID? = nil, quiet: Bool = false,
                      current: () throws -> Bool, willSubmit: () throws -> Void = {}) async throws -> Bool {
        guard try current() else { return false }
        var file: URL?
        var attachment: URL?
        defer { if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }
        if let post = thumbnail, !post.isDeleted, let source = post.sampleURL ?? post.previewURL,
           ["jpg", "jpeg", "png", "gif"].contains(source.pathExtension.lowercased()) {
            let blacklist = try store.preferences(for: payload.identityID).blacklist
            if BlacklistMatcher.deniers(for: post, rules: blacklist.components(separatedBy: .newlines)).isEmpty {
                file = try? await OriginalFileTransfer.download(url: source, filename: "preview." + source.pathExtension, context: context)
                if let file, try current(), BlacklistMatcher.deniers(for: post, rules: try store.preferences(for: payload.identityID).blacklist.components(separatedBy: .newlines)).isEmpty { attachment = file }
            }
        }
        guard try current() else { return false }
        do {
            try willSubmit(); try Task.checkCancellation()
            try await backend.add(FollowNotificationDelivery(payload: payload, title: title,
                body: AppQuantity.notificationPosts.string(count), attachment: attachment, eventID: eventID, quiet: quiet))
            if try !current() { remove(identityID: payload.identityID, followIDs: [payload.followID]); return false }
            return true
        } catch {
            if Task.isCancelled || (try? current()) != true { remove(identityID: payload.identityID, followIDs: [payload.followID]) }
            throw error
        }
    }
}
