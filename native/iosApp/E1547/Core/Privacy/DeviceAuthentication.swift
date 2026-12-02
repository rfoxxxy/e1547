import Foundation
import LocalAuthentication

enum DeviceBiometry: Sendable { case none, touchID, faceID }
@MainActor protocol DeviceAuthenticating {
    var available: Bool { get }
    var biometry: DeviceBiometry { get }
    func authenticate(reason: String) async throws -> Bool
    func cancel()
}
@MainActor final class SystemDeviceAuthentication: DeviceAuthenticating {
    private var current: LAContext?
    private var attempt = UUID()
    var available: Bool {
        let context = LAContext()
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }
    var biometry: DeviceBiometry {
        let context = LAContext(); _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType { case .faceID: return .faceID; case .touchID: return .touchID; default: return .none }
    }
    func authenticate(reason: String) async throws -> Bool {
        cancel()
        let context = LAContext(); current = context
        let attempt = UUID(); self.attempt = attempt
        defer { if current === context { current = nil } }
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { throw AppLockError.biometryUnavailable }
        context.localizedCancelTitle = String(localized: "action.cancel")
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, Error>) in
                context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { @Sendable success, error in
                    if success { continuation.resume(returning: true) }
                    else {
                        let code = (error as? LAError)?.code
                        let cancelled = code == LAError.Code.userCancel || code == LAError.Code.appCancel || code == LAError.Code.systemCancel
                        let failure: AppLockError = cancelled ? .cancelled : .authentication
                        continuation.resume(throwing: failure)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard self?.attempt == attempt else { return }
                self?.cancel()
            }
        }
    }
    func cancel() { attempt = UUID(); current?.invalidate(); current = nil }
}
@MainActor final class UnavailableDeviceAuthentication: DeviceAuthenticating {
    var available: Bool { false }
    var biometry: DeviceBiometry { .none }
    func authenticate(reason: String) async throws -> Bool { throw AppLockError.biometryUnavailable }
    func cancel() {}
}
