import Foundation
import Security

struct CloudflareCookie: Codable, Sendable, Equatable {
    var name: String
    var value: String
    var domain: String
    var path: String
    var expires: Date?
    var secure: Bool

    static func isCloudflare(_ name: String) -> Bool {
        !name.hasPrefix("cf_chl") && (name.hasPrefix("cf_") || name.hasPrefix("__cf"))
    }
    func matches(host: String, now: Date = .now) -> Bool {
        let domain = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
        return (host == domain || host.hasSuffix(".\(domain)")) && (expires.map { $0 > now } ?? true)
    }
}

struct IdentitySecrets: Codable, Sendable, Equatable {
    var apiKey: String?
    var headers: [String: String] = [:]
    var cookies: [CloudflareCookie] = []
    func cookieHeader(host: String) -> String? {
        var pairs = cookiePairs(headers.first { $0.key.lowercased() == "cookie" }?.value ?? "")
        let valid = cookies.filter { $0.matches(host: host) && CloudflareCookie.isCloudflare($0.name) }
        for cookie in valid {
            pairs.removeAll { $0.0 == cookie.name }
            pairs.append((cookie.name, cookie.value))
        }
        return pairs.map { "\($0.0)=\($0.1)" }.joined(separator: "; ").nilIfEmpty
    }
    mutating func clearCloudflareCookies() {
        cookies = []
        for key in headers.keys where key.lowercased() == "cookie" {
            headers[key] = cookiePairs(headers[key] ?? "").filter { !CloudflareCookie.isCloudflare($0.0) && !$0.0.hasPrefix("cf_chl") }
                .map { "\($0.0)=\($0.1)" }.joined(separator: "; ").nilIfEmpty
        }
    }
}

func cookiePairs(_ header: String) -> [(String, String)] {
    header.split(separator: ";").compactMap { pair in
        guard let equals = pair.firstIndex(of: "=") else { return nil }
        let name = pair[..<equals].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        return (name, String(pair[pair.index(after: equals)...]).trimmingCharacters(in: .whitespaces))
    }

}

@MainActor protocol SecretStorage {
    func read(_ identityID: UUID) throws -> IdentitySecrets?
    func write(_ secrets: IdentitySecrets, for identityID: UUID) throws
    func remove(_ identityID: UUID) throws
}

struct KeychainFailure: Error { let status: OSStatus }

@MainActor final class KeychainVault: SecretStorage {
    private let service: String
    init(service: String = "me.alexsyw.e1547.identities") { self.service = service }
    private func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: id.uuidString]
    }
    func read(_ identityID: UUID) throws -> IdentitySecrets? {
        var query = query(identityID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainFailure(status: status) }
        return try JSONDecoder().decode(IdentitySecrets.self, from: data)
    }
    func write(_ secrets: IdentitySecrets, for identityID: UUID) throws {
        let data = try JSONEncoder().encode(secrets)
        let query = query(identityID)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var added = query
            added[kSecValueData as String] = data
            added[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let result = SecItemAdd(added as CFDictionary, nil)
            guard result == errSecSuccess else { throw KeychainFailure(status: result) }
        } else if status != errSecSuccess { throw KeychainFailure(status: status) }
    }
    func remove(_ identityID: UUID) throws {
        let status = SecItemDelete(query(identityID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainFailure(status: status) }
    }
}
