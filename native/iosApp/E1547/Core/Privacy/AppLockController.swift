import Foundation
import Observation
import SwiftUI

enum AppLockError: Error, Equatable, Sendable {
    case invalidPIN, mismatch, incorrectPIN, authentication, biometryUnavailable, storage, cancelled
    var message: LocalizedStringKey {
        switch self {
        case .invalidPIN: "privacy.pin.empty"
        case .mismatch: "privacy.pin.mismatch"
        case .incorrectPIN: "privacy.pin.incorrect"
        case .authentication: "privacy.authentication.failed"
        case .biometryUnavailable: "privacy.biometry.unavailable"
        case .storage: "privacy.storage.failed"
        case .cancelled: "privacy.authentication.cancelled"
        }
    }
}

@MainActor @Observable final class AppLockController {
    private(set) var isUnlocked = false
    private(set) var hasPIN = false
    private(set) var biometricEnabled: Bool
    private(set) var hideInSwitcher: Bool
    private(set) var biometricAvailable = false
    private(set) var biometry: DeviceBiometry = .none
    private(set) var authenticating = false
    private(set) var error: AppLockError?
    private(set) var storageLoaded = false
    private(set) var lockCycle = UUID()
    var enabled: Bool { hasPIN || biometricEnabled || !storageLoaded }
    @ObservationIgnored var visibilityChanged: (() -> Void)?
    @ObservationIgnored private let storage: any AppPINStorage
    @ObservationIgnored private let authentication: any DeviceAuthenticating
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let diagnostics: NativeDiagnostics?
    @ObservationIgnored private var credential: PINCredential?
    @ObservationIgnored private var generation = UUID()
    /// Matches the reference app: an unlocked session survives shorter absences.
    static let relockAfter: Duration = .seconds(60 * 60)
    @ObservationIgnored private let now: () -> ContinuousClock.Instant
    @ObservationIgnored private let relockDelay: Duration
    @ObservationIgnored private var hiddenAt: ContinuousClock.Instant?
    init(storage: any AppPINStorage, authentication: any DeviceAuthenticating, defaults: UserDefaults, diagnostics: NativeDiagnostics? = nil,
         relockAfter: Duration = AppLockController.relockAfter, now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.storage = storage; self.authentication = authentication; self.defaults = defaults; self.diagnostics = diagnostics
        relockDelay = relockAfter; self.now = now
        biometricEnabled = defaults.bool(forKey: "privacy.biometric")
        hideInSwitcher = defaults.bool(forKey: "privacy.hideSwitcher")
        // Synchronous load establishes the navigation gate before first consume.
        reloadStorage()
        refreshCapabilities()
    }
    func reloadStorage() {
        do {
            credential = try storage.read(); hasPIN = credential != nil
            if let policy = try storage.readBiometricPolicy() { biometricEnabled = policy }
            else { try storage.writeBiometricPolicy(biometricEnabled) } // Seed an existing enabled preference on upgrade.
            defaults.set(biometricEnabled, forKey: "privacy.biometric")
            storageLoaded = true; error = nil; isUnlocked = !enabled
        } catch { storageLoaded = false; isUnlocked = false; self.error = .storage }
        visibilityChanged?()
    }
    func refreshCapabilities() { biometricAvailable = authentication.available; biometry = authentication.biometry }
    func lock() {
        guard enabled else { return }
        generation = UUID(); authentication.cancel(); authenticating = false; isUnlocked = false; error = nil
        lockCycle = UUID()
        visibilityChanged?(); log("lock.locked")
    }
    /// A locked gate restarts its cycle; an unlocked session only relocks after a long absence.
    func enteredBackground() {
        if isUnlocked { if hiddenAt == nil { hiddenAt = now() } } else { lock() }
    }
    /// The last scene is gone while the process lives on: the next scene starts locked, as a cold start does.
    func allScenesDisconnected() {
        hiddenAt = nil
        if enabled { log("lock.scenes.ended") }
        lock()
    }
    func becameActive() {
        if let since = hiddenAt {
            hiddenAt = nil
            if now() - since >= relockDelay { lock() }
        }
        if !storageLoaded, !isUnlocked { reloadStorage() }
        refreshCapabilities(); visibilityChanged?()
    }
    func setHideInSwitcher(_ value: Bool) {
        hideInSwitcher = value; defaults.set(value, forKey: "privacy.hideSwitcher"); visibilityChanged?()
    }
    func setBiometricEnabled(_ value: Bool) throws {
        guard isUnlocked else { throw AppLockError.authentication }
        if value, !authentication.available { throw AppLockError.biometryUnavailable }
        try storage.writeBiometricPolicy(value)
        biometricEnabled = value; defaults.set(value, forKey: "privacy.biometric")
        if enabled { lock() } else { isUnlocked = true; visibilityChanged?() }
        log("lock.biometry.changed")
    }
    func setPIN(_ pin: String, confirmation: String) async throws {
        guard isUnlocked else { throw AppLockError.authentication }
        guard !pin.isEmpty else { throw AppLockError.invalidPIN }
        guard Data(pin.utf8) == Data(confirmation.utf8) else { throw AppLockError.mismatch }
        let generation = generation
        let value = try await Task.detached(priority: .userInitiated) { try PINCredential.create(pin) }.value
        try Task.checkCancellation()
        guard self.generation == generation, isUnlocked else { throw CancellationError() }
        try storage.write(value)
        credential = value; hasPIN = true; storageLoaded = true
        lock(); log("lock.pin.changed")
    }
    func removePIN() throws {
        guard isUnlocked else { throw AppLockError.authentication }
        try storage.remove(); credential = nil; hasPIN = false; storageLoaded = true
        if enabled { lock() } else { isUnlocked = true; visibilityChanged?() }
        log("lock.pin.removed")
    }
    func unlock(pin: String) async {
        guard !authenticating, let credential, storageLoaded else { return }
        let generation = generation; authenticating = true; error = nil
        defer { if self.generation == generation { authenticating = false } }
        do {
            let accepted = try await Task.detached(priority: .userInitiated) { try credential.verifies(pin) }.value
            try Task.checkCancellation()
            guard generation == self.generation else { return }
            if accepted { isUnlocked = true; visibilityChanged?(); log("lock.unlocked.pin") }
            else { error = .incorrectPIN; log("lock.rejected.pin") }
        } catch { if generation == self.generation { self.error = error as? AppLockError ?? .storage } }
    }
    func unlockWithDevice() async {
        guard biometricEnabled, !isUnlocked, !authenticating else { return }
        let generation = generation; authenticating = true; error = nil
        defer { if self.generation == generation { authenticating = false } }
        do {
            let accepted = try await authentication.authenticate(reason: String(localized: "privacy.authentication.reason"))
            try Task.checkCancellation()
            guard generation == self.generation else { return }
            if accepted { isUnlocked = true; visibilityChanged?(); log("lock.unlocked.device") }
            else { error = .authentication }
        } catch { if generation == self.generation { self.error = error as? AppLockError ?? .authentication; log("lock.rejected.device") } }
    }
    private func log(_ event: String) { if let diagnostics { Task { await diagnostics.record(.info, source: "privacy", event: event) } } }
}
