import XCTest
import UIKit
@testable import E1547

@MainActor final class AppLockTests: XCTestCase {
    func testPINUsesSaltAndExactUTF8WithoutPlaintextPersistence() throws {
        let value = try PINCredential.create("１２3\u{0000}🐾")
        let other = try PINCredential.create("１２3\u{0000}🐾")
        XCTAssertTrue(value.valid)
        XCTAssertNotEqual(value.salt, other.salt)
        XCTAssertTrue(try value.verifies("１２3\u{0000}🐾"))
        XCTAssertFalse(try value.verifies("１２3"))
        XCTAssertFalse(try value.verifies("123\u{0000}🐾"))
        let encoded = try JSONEncoder().encode(value)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("🐾"))
        XCTAssertThrowsError(try PINCredential.create(""))
    }
    func testStartupLockGatesPendingLinkBeforeFirstConsume() async throws {
        let context = LockTestContext(), storage = MemoryPINStorage(value: try PINCredential.create("1234"))
        let lock = AppLockController(storage: storage, authentication: context.authentication, defaults: context.defaults)
        XCTAssertFalse(lock.isUnlocked)
        let navigation = AppNavigation(defaults: context.defaults, isUnlocked: lock.isUnlocked)
        navigation.receive(URL(string: "https://e926.net/posts/1000")!)
        let identity = Identity(id: UUID(), host: "https://e926.net", username: nil)
        navigation.consume(onboardingComplete: true, identity: identity)
        XCTAssertTrue(navigation.browsePath.isEmpty); XCTAssertNotNil(navigation.pending)
        await lock.unlock(pin: "wrong")
        XCTAssertFalse(lock.isUnlocked); XCTAssertEqual(lock.error, .incorrectPIN)
        await lock.unlock(pin: "1234")
        navigation.isUnlocked = lock.isUnlocked
        navigation.consume(onboardingComplete: true, identity: identity)
        XCTAssertEqual(navigation.browsePath, [.post(1000)]); XCTAssertNil(navigation.pending)
    }
    func testRegistrationConfirmationPersistenceAndSettingsChangesRelock() async throws {
        let context = LockTestContext(), storage = MemoryPINStorage()
        let lock = AppLockController(storage: storage, authentication: context.authentication, defaults: context.defaults)
        XCTAssertTrue(lock.isUnlocked)
        do { try await lock.setPIN("12", confirmation: "13"); XCTFail("Mismatched confirmation accepted") }
        catch { XCTAssertEqual(error as? AppLockError, .mismatch) }
        XCTAssertFalse(lock.hasPIN)
        try await lock.setPIN("12", confirmation: "12")
        XCTAssertTrue(lock.hasPIN); XCTAssertFalse(lock.isUnlocked)
        let restarted = AppLockController(storage: storage, authentication: context.authentication, defaults: context.defaults)
        XCTAssertFalse(restarted.isUnlocked)
        await restarted.unlock(pin: "12")
        XCTAssertTrue(restarted.isUnlocked)
        try restarted.removePIN()
        XCTAssertFalse(restarted.enabled); XCTAssertTrue(restarted.isUnlocked)
        try restarted.setBiometricEnabled(true)
        XCTAssertFalse(restarted.isUnlocked)
        XCTAssertTrue(context.defaults.bool(forKey: "privacy.biometric"))
    }
    func testFailedAndCancelledDeviceAuthenticationRemainLocked() async throws {
        let context = LockTestContext(); context.defaults.set(true, forKey: "privacy.biometric")
        let lock = AppLockController(storage: MemoryPINStorage(), authentication: context.authentication, defaults: context.defaults)
        let rejected = Task { await lock.unlockWithDevice() }
        await waitForRequest(context.authentication)
        context.authentication.complete(.success(false)); await rejected.value
        XCTAssertFalse(lock.isUnlocked); XCTAssertEqual(lock.error, .authentication)
        let cancelled = Task { await lock.unlockWithDevice() }
        await waitForRequest(context.authentication)
        context.authentication.complete(.failure(AppLockError.cancelled)); await cancelled.value
        XCTAssertFalse(lock.isUnlocked); XCTAssertEqual(lock.error, .cancelled)
        let accepted = Task { await lock.unlockWithDevice() }
        await waitForRequest(context.authentication)
        context.authentication.complete(.success(true)); await accepted.value
        XCTAssertTrue(lock.isUnlocked)
    }
    func testBackgroundRejectsLateAuthenticationWithoutRelockingOnActivation() async {
        let context = LockTestContext(); context.defaults.set(true, forKey: "privacy.biometric")
        let lock = context.lock(MemoryPINStorage())
        let request = Task { await lock.unlockWithDevice() }
        await waitForRequest(context.authentication)
        lock.enteredBackground()
        context.authentication.complete(.success(true)); await request.value
        XCTAssertFalse(lock.isUnlocked)
        let next = Task { await lock.unlockWithDevice() }
        await waitForRequest(context.authentication)
        lock.becameActive() // Includes returning from the system authentication UI.
        context.authentication.complete(.success(true)); await next.value
        XCTAssertTrue(lock.isUnlocked)
        lock.becameActive(); XCTAssertTrue(lock.isUnlocked)
        context.hide(lock, for: AppLockController.relockAfter); XCTAssertFalse(lock.isUnlocked)
    }
    func testUnlockedAppRelocksOnlyAfterBeingHiddenForAnHour() async throws {
        let context = LockTestContext()
        let lock = context.lock(MemoryPINStorage(value: try PINCredential.create("1234")))
        await lock.unlock(pin: "1234"); XCTAssertTrue(lock.isUnlocked)
        lock.enteredBackground(); XCTAssertTrue(lock.isUnlocked, "Hiding alone keeps the session")
        context.instant += AppLockController.relockAfter - .seconds(1); lock.becameActive()
        XCTAssertTrue(lock.isUnlocked)
        context.hide(lock, for: AppLockController.relockAfter - .seconds(1))
        context.hide(lock, for: AppLockController.relockAfter - .seconds(1))
        XCTAssertTrue(lock.isUnlocked, "Each hide measures its own absence")
        lock.becameActive(); XCTAssertTrue(lock.isUnlocked, "Activation without backgrounding never relocks")
        context.hide(lock, for: AppLockController.relockAfter); XCTAssertFalse(lock.isUnlocked)
        context.hide(lock, for: .seconds(1)); XCTAssertFalse(lock.isUnlocked, "A locked app stays locked")
    }
    /// Android parity: the hour of grace belongs to a hidden scene, not to a process that outlived every scene.
    func testANewSceneAfterTheLastSceneDisconnectedStartsLockedLikeAColdStart() async throws {
        let context = LockTestContext()
        let lock = context.lock(MemoryPINStorage(value: try PINCredential.create("1234")))
        await lock.unlock(pin: "1234"); XCTAssertTrue(lock.isUnlocked)
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.windows.first)
        let scene = try XCTUnwrap(window.windowScene)
        // A private center keeps the host app's own coordinator out of this test.
        let center = NotificationCenter()
        let coordinator = AppPrivacyCoordinator(lock: lock, defaults: context.defaults, center: center)
        coordinator.register(window: window)
        lock.enteredBackground(); XCTAssertTrue(lock.isUnlocked, "Hiding alone keeps the session")
        center.post(name: UIScene.didDisconnectNotification, object: scene)
        XCTAssertFalse(lock.isUnlocked, "The process outlived its last scene")
        context.instant += .seconds(5); lock.becameActive()
        XCTAssertFalse(lock.isUnlocked, "A new scene within the hour still starts locked")
        await lock.unlock(pin: "1234"); XCTAssertTrue(lock.isUnlocked)
        context.hide(lock, for: .seconds(5)); XCTAssertTrue(lock.isUnlocked, "The ordinary grace still applies afterwards")
    }
    func testANewSceneWithoutALockStaysOpen() async throws {
        let context = LockTestContext()
        let lock = context.lock(MemoryPINStorage())
        XCTAssertTrue(lock.isUnlocked)
        lock.enteredBackground(); lock.allScenesDisconnected(); lock.becameActive()
        XCTAssertTrue(lock.isUnlocked, "A cold start without a PIN or biometrics is open")
    }
    func testUnavailableBiometryAndStorageFailureFailClosed() throws {
        let context = LockTestContext(), storage = FailingPINStorage()
        let lock = AppLockController(storage: storage, authentication: UnavailableDeviceAuthentication(), defaults: context.defaults)
        XCTAssertFalse(lock.isUnlocked); XCTAssertTrue(lock.enabled); XCTAssertEqual(lock.error, .storage)
        storage.failing = false; lock.reloadStorage()
        XCTAssertTrue(lock.isUnlocked)
        XCTAssertThrowsError(try lock.setBiometricEnabled(true))
        XCTAssertFalse(lock.biometricEnabled)
        lock.setHideInSwitcher(true)
        XCTAssertTrue(context.defaults.bool(forKey: "privacy.hideSwitcher"))
    }
    func testInstallationNamespaceIsStableWithinInstallAndChangesAfterContainerReset() throws {
        let directory = URL.temporaryDirectory.appending(path: "privacy-install-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try PINInstallation.service(directory: directory)
        XCTAssertEqual(try PINInstallation.service(directory: directory), first)
        XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        try FileManager.default.removeItem(at: directory)
        XCTAssertNotEqual(try PINInstallation.service(directory: directory), first)
    }
    func testCorruptOrUncreatableInstallMarkerNeverCreatesAnotherNamespace() throws {
        let directory = URL.temporaryDirectory.appending(path: "privacy-corrupt-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try PINInstallation.service(directory: directory)
        let marker = directory.appending(path: "installation-id")
        try Data("corrupt".utf8).write(to: marker)
        XCTAssertThrowsError(try PINInstallation.service(directory: directory))
        XCTAssertEqual(try Data(contentsOf: marker), Data("corrupt".utf8))
        XCTAssertThrowsError(try PINInstallation.service(directory: marker.appending(path: "invalid-child")))
        let context = LockTestContext()
        let lock = AppLockController(storage: InstallationPINStorage(directory: directory), authentication: context.authentication, defaults: context.defaults)
        XCTAssertFalse(lock.isUnlocked); XCTAssertTrue(lock.enabled); XCTAssertEqual(lock.error, .storage)
    }
    func testImmediateRelockGatesNavigationWithoutWaitingForViewUpdate() async throws {
        let context = LockTestContext()
        let lock = context.lock(MemoryPINStorage(value: try PINCredential.create("1234")))
        await lock.unlock(pin: "1234")
        let navigation = AppNavigation(defaults: context.defaults, isUnlocked: true, unlockProvider: { lock.isUnlocked })
        navigation.receive(URL(string: "https://e926.net/posts/1000")!)
        context.hide(lock, for: AppLockController.relockAfter)
        navigation.consume(onboardingComplete: true, identity: Identity(id: UUID(), host: "https://e926.net", username: nil))
        XCTAssertTrue(navigation.isUnlocked, "The UI mirror has intentionally not rendered yet")
        XCTAssertTrue(navigation.browsePath.isEmpty); XCTAssertNotNil(navigation.pending)
    }
    func testBiometricPolicySurvivesLostDefaultsAndSeedsExistingEnabledPreference() throws {
        let context = LockTestContext(), storage = MemoryPINStorage()
        context.defaults.set(true, forKey: "privacy.biometric")
        let upgraded = AppLockController(storage: storage, authentication: context.authentication, defaults: context.defaults)
        XCTAssertTrue(upgraded.biometricEnabled); XCTAssertFalse(upgraded.isUnlocked)
        XCTAssertEqual(try storage.readBiometricPolicy(), true)
        context.defaults.removeObject(forKey: "privacy.biometric")
        let reopened = AppLockController(storage: storage, authentication: context.authentication, defaults: context.defaults)
        XCTAssertTrue(reopened.biometricEnabled); XCTAssertFalse(reopened.isUnlocked)
    }
    func testUnreadableBiometricPolicyFailsClosedEvenWhenDefaultsAreEmpty() {
        let context = LockTestContext()
        let lock = AppLockController(storage: FailingPolicyStorage(), authentication: context.authentication, defaults: context.defaults)
        XCTAssertFalse(lock.isUnlocked); XCTAssertTrue(lock.enabled); XCTAssertEqual(lock.error, .storage)
    }
    func testExplicitUITestHostNeverReadsUserLockOrEnablesAuthentication() throws {
        #if DEBUG
        XCTAssertNotNil(DebugUIFixture.active)
        XCTAssertFalse(AppServices.shared.lock.enabled)
        XCTAssertTrue(AppServices.shared.lock.isUnlocked)
        XCTAssertFalse(AppServices.shared.lock.biometricAvailable)
        #endif
    }
    private func waitForRequest(_ authentication: LockTestAuthentication) async {
        let deadline = ContinuousClock.now + .seconds(2)
        while authentication.pending == nil, ContinuousClock.now < deadline { await Task.yield() }
        XCTAssertNotNil(authentication.pending)
    }
}
@MainActor private final class LockTestContext {
    let suite = "lock.tests." + UUID().uuidString
    let defaults: UserDefaults
    let authentication = LockTestAuthentication()
    var instant = ContinuousClock.now
    init() { defaults = UserDefaults(suiteName: suite)! }
    func lock(_ storage: any AppPINStorage) -> AppLockController {
        AppLockController(storage: storage, authentication: authentication, defaults: defaults, now: { [unowned self] in instant })
    }
    func hide(_ lock: AppLockController, for duration: Duration) {
        lock.enteredBackground(); instant += duration; lock.becameActive()
    }
}
@MainActor private final class LockTestAuthentication: DeviceAuthenticating {
    var available = true
    var biometry: DeviceBiometry = .faceID
    var pending: CheckedContinuation<Bool, Error>?
    func authenticate(reason: String) async throws -> Bool { try await withCheckedThrowingContinuation { pending = $0 } }
    func cancel() {} // Intentionally allows the stale callback to arrive.
    func complete(_ result: Result<Bool, Error>) { let value = pending; pending = nil; value?.resume(with: result) }
}
@MainActor private final class FailingPINStorage: AppPINStorage {
    var failing = true
    var policy: Bool?
    func readBiometricPolicy() throws -> Bool? { policy }
    func writeBiometricPolicy(_ enabled: Bool) throws { policy = enabled }
    func read() throws -> PINCredential? { if failing { throw AppLockError.storage }; return nil }
    func write(_ credential: PINCredential) throws {}
    func remove() throws {}
}

@MainActor private final class FailingPolicyStorage: AppPINStorage {
    func read() throws -> PINCredential? { nil }
    func write(_ credential: PINCredential) throws {}
    func remove() throws {}
    func readBiometricPolicy() throws -> Bool? { throw AppLockError.storage }
    func writeBiometricPolicy(_ enabled: Bool) throws { throw AppLockError.storage }
}
