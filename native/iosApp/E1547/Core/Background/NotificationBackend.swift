import Foundation
import UserNotifications

struct FollowNotificationDelivery: Sendable {
    let payload: FollowNotificationIntent
    let title: String
    let body: String
    let attachment: URL?
    var eventID: UUID? = nil
    var quiet = false
}

@MainActor protocol FollowNotificationBackend {
    func register(delegate: any UNUserNotificationCenterDelegate)
    func requestPermission() async
    func authorization() async -> Int
    func identifiers() async -> [String]
    func receipts() async -> [String: String]
    func remove(_ identifiers: [String])
    func add(_ delivery: FollowNotificationDelivery) async throws
}
extension FollowNotificationBackend {
    func register(delegate: any UNUserNotificationCenterDelegate) {}
    func receipts() async -> [String: String] { [:] }
}

/// Only this adapter handles Objective-C notification objects. Callback data is
/// copied to Sendable values before returning to the native orchestration.
@MainActor final class SystemFollowNotificationBackend: FollowNotificationBackend {
    private let center = UNUserNotificationCenter.current()
    func register(delegate: any UNUserNotificationCenterDelegate) { center.delegate = delegate }
    func requestPermission() async { _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge]) }
    func authorization() async -> Int {
        await withCheckedContinuation { continuation in
            center.getNotificationSettings { @Sendable settings in continuation.resume(returning: settings.authorizationStatus.rawValue) }
        }
    }
    func identifiers() async -> [String] {
        let pending: [String] = await withCheckedContinuation { continuation in
            center.getPendingNotificationRequests { @Sendable values in continuation.resume(returning: values.map(\.identifier)) }
        }
        let delivered: [String] = await withCheckedContinuation { continuation in
            center.getDeliveredNotifications { @Sendable values in continuation.resume(returning: values.map { $0.request.identifier }) }
        }
        return Array(Set(pending + delivered))
    }
    func remove(_ identifiers: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }
    func receipts() async -> [String: String] {
        let delivered: [String: String] = await withCheckedContinuation { continuation in
            center.getDeliveredNotifications { @Sendable values in
                continuation.resume(returning: Dictionary(values.compactMap { value in
                    (value.request.content.userInfo["delivery"] as? String).map { (value.request.identifier, $0) }
                }, uniquingKeysWith: { _, last in last }))
            }
        }
        let pending: [String: String] = await withCheckedContinuation { continuation in
            center.getPendingNotificationRequests { @Sendable values in
                continuation.resume(returning: Dictionary(values.compactMap { value in
                    (value.content.userInfo["delivery"] as? String).map { (value.identifier, $0) }
                }, uniquingKeysWith: { _, last in last }))
            }
        }
        return delivered.merging(pending, uniquingKeysWith: { _, last in last })
    }
    func add(_ delivery: FollowNotificationDelivery) async throws {
        let content = UNMutableNotificationContent()
        content.title = delivery.title; content.body = delivery.body
        if !delivery.quiet { content.sound = .default }
        else { content.interruptionLevel = .passive }
        content.threadIdentifier = "follows/" + delivery.payload.identityID.uuidString
        content.userInfo = delivery.payload.userInfo
        if let eventID = delivery.eventID { content.userInfo["delivery"] = eventID.uuidString }
        if let file = delivery.attachment, let attachment = try? UNNotificationAttachment(identifier: "preview", url: file) { content.attachments = [attachment] }
        try await center.add(UNNotificationRequest(identifier: delivery.payload.identifier, content: content, trigger: nil))
    }
}
