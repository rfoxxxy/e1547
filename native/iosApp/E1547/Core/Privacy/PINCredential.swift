import CommonCrypto
import Foundation
import Security

struct PINCredential: Codable, Sendable, Equatable {
    let version: Int
    let iterations: UInt32
    let salt: Data
    let verifier: Data
    static let workFactor: UInt32 = 600_000
    var valid: Bool { version == 1 && iterations == Self.workFactor && salt.count == 32 && verifier.count == 32 }
    static func create(_ pin: String) throws -> Self {
        guard !pin.isEmpty else { throw AppLockError.invalidPIN }
        var salt = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, salt.count, &salt) == errSecSuccess else { throw AppLockError.storage }
        let saltData = Data(salt)
        return Self(version: 1, iterations: workFactor, salt: saltData, verifier: try derive(pin, salt: saltData))
    }
    func verifies(_ pin: String) throws -> Bool {
        guard valid else { throw AppLockError.storage }
        let candidate = try Self.derive(pin, salt: salt)
        var difference: UInt8 = 0
        for (left, right) in zip(candidate, verifier) { difference |= left ^ right }
        return difference == 0
    }
    private static func derive(_ pin: String, salt: Data) throws -> Data {
        // PBKDF2-HMAC-SHA256 / 600,000: OWASP Password Storage Cheat Sheet.
        // CommonCrypto is native on all supported iOS versions. UTF-8 input is
        // length-delimited and neither normalized nor truncated.
        var result = [UInt8](repeating: 0, count: 32)
        let status = pin.utf8CString.withUnsafeBufferPointer { password in
            salt.withUnsafeBytes { saltBytes in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password.baseAddress, password.count - 1,
                    saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), workFactor, &result, 32)
            }
        }
        guard status == kCCSuccess else { throw AppLockError.storage }
        return Data(result)
    }
}

@MainActor protocol AppPINStorage {
    func read() throws -> PINCredential?
    func write(_ credential: PINCredential) throws
    func remove() throws
    func readBiometricPolicy() throws -> Bool?
    func writeBiometricPolicy(_ enabled: Bool) throws
}
@MainActor enum PINInstallation {
    static func service(directory: URL) throws -> String {
        let manager = FileManager.default
        let marker = directory.appending(path: "installation-id")
        let id: UUID
        if (try? manager.destinationOfSymbolicLink(atPath: marker.path)) != nil { throw AppLockError.storage }
        if manager.fileExists(atPath: marker.path) {
            let attributes = try marker.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
                  let value = String(data: try Data(contentsOf: marker), encoding: .utf8),
                  let existing = UUID(uuidString: value) else { throw AppLockError.storage }
            id = existing
        } else {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            id = UUID()
            try Data(id.uuidString.utf8).write(to: marker, options: .atomic)
            let handle = try FileHandle(forWritingTo: marker)
            defer { try? handle.close() }
            try handle.synchronize()
        }
        var protectedDirectory = directory
        var attributes = URLResourceValues(); attributes.isExcludedFromBackup = true
        try protectedDirectory.setResourceValues(attributes)
        try manager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: marker.path)
        return "me.alexsyw.e1547.app-lock." + id.uuidString
    }
}
/// Resolve the container-owned namespace on every operation. Failed/corrupt
/// reads remain retryable and never fall back to a new, empty Keychain service.
@MainActor final class InstallationPINStorage: AppPINStorage {
    let directory: URL
    init(directory: URL) { self.directory = directory }
    private func storage() throws -> KeychainPINStorage { KeychainPINStorage(service: try PINInstallation.service(directory: directory)) }
    func read() throws -> PINCredential? { try storage().read() }
    func write(_ credential: PINCredential) throws { try storage().write(credential) }
    func remove() throws { try storage().remove() }
    func readBiometricPolicy() throws -> Bool? { try storage().readBiometricPolicy() }
    func writeBiometricPolicy(_ enabled: Bool) throws { try storage().writeBiometricPolicy(enabled) }
}
@MainActor final class KeychainPINStorage: AppPINStorage {
    private let service: String
    init(service: String) { self.service = service }
    private var query: [String: Any] { query(account: "pin") }
    private func query(account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    func readBiometricPolicy() throws -> Bool? {
        var query = query(account: "device-authentication"); query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let value = try? JSONDecoder().decode(Bool.self, from: data) else { throw AppLockError.storage }
        return value
    }
    func writeBiometricPolicy(_ enabled: Bool) throws {
        let query = query(account: "device-authentication"), data = try JSONEncoder().encode(enabled)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var added = query; added[kSecValueData as String] = data
            added[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(added as CFDictionary, nil) == errSecSuccess else { throw AppLockError.storage }
        } else if status != errSecSuccess { throw AppLockError.storage }
    }
    func read() throws -> PINCredential? {
        var query = query; query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let value = try? JSONDecoder().decode(PINCredential.self, from: data), value.valid else { throw AppLockError.storage }
        return value
    }
    func write(_ credential: PINCredential) throws {
        guard credential.valid else { throw AppLockError.storage }
        let data = try JSONEncoder().encode(credential)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var query = query; query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else { throw AppLockError.storage }
        } else if status != errSecSuccess { throw AppLockError.storage }
    }
    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw AppLockError.storage }
    }
}
@MainActor final class MemoryPINStorage: AppPINStorage {
    private var value: PINCredential?
    private var biometric: Bool?
    init(value: PINCredential? = nil, biometric: Bool? = nil) { self.value = value; self.biometric = biometric }
    func read() throws -> PINCredential? { value }
    func write(_ credential: PINCredential) throws { value = credential }
    func remove() throws { value = nil }
    func readBiometricPolicy() throws -> Bool? { biometric }
    func writeBiometricPolicy(_ enabled: Bool) throws { biometric = enabled }
}
