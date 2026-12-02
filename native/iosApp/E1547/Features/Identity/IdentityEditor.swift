import SwiftUI

struct IdentityEditor: View {
    @Environment(\.dismiss) private var dismiss
    let store: IdentityStore
    let identity: Identity?
    let onSave: (Identity) -> Void
    @State private var host: String
    @State private var authenticated: Bool
    @State private var username: String
    @State private var apiKey = ""
    @State private var credentials = IdentityEditorCredentials()
    @State private var errorKey: String?

    init(store: IdentityStore, identity: Identity? = nil, onSave: @escaping (Identity) -> Void) {
        self.store = store; self.identity = identity; self.onSave = onSave
        _host = State(initialValue: identity?.host ?? "https://e926.net")
        _username = State(initialValue: identity?.username ?? "")
        _authenticated = State(initialValue: identity?.username != nil)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("identity.host", text: $host).keyboardType(.URL).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().disabled(identity != nil)
                } footer: { Text("identity.host.help") }
                Section {
                    Toggle("identity.authenticate", isOn: $authenticated)
                    if authenticated {
                        TextField("identity.username", text: $username).textContentType(.username)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField(LocalizedStringKey(identity == nil ? "identity.apiKey" : "identity.apiKey.keep"), text: $apiKey)
                            .keyboardType(.asciiCapable).textInputAutocapitalization(.never).autocorrectionDisabled()
                        if let base = try? IdentityStore.normalizedHost(host), IdentityDefaults.isCanonicalSite(base), let url = URL(string: base) {
                            Link("identity.apiKey.help", destination: url.appending(path: "api_keys"))
                            Link("identity.signup", destination: url.appending(path: "users/new"))
                        }
                    }
                }
                .disabled(!credentials.isLoaded)
                Section {
                    TextEditor(text: $credentials.headers).font(.body.monospaced()).frame(minHeight: 88)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel("identity.headers")
                } header: { Text("identity.headers") } footer: { Text("identity.headers.help") }
                .disabled(!credentials.isLoaded)
                if let errorKey { Text(LocalizedStringKey(errorKey)).foregroundStyle(.red) }
                if credentials.loadFailed { Button("action.retry", action: load) }
            }
            .navigationTitle(LocalizedStringKey(identity == nil ? "identity.add" : "identity.edit"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("action.cancel") { dismiss() } }
            }
            .flowFooter {
                    FlowActionButton(title: "action.save", action: save)
                        .disabled(!credentials.isLoaded || (authenticated && username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
            .task { load() }
        }
    }
    private func load() {
        guard !credentials.isLoaded else { return }
        do {
            try credentials.load(store: store, identityID: identity?.id)
            errorKey = nil
        } catch { errorKey = "error.storage" }
    }
    private func save() {
        do {
            let updated = try credentials.updatedSecrets(authenticated: authenticated, username: username,
                apiKey: apiKey, originalUsername: identity?.username)
            let saved = try store.save(id: identity?.id, host: host, username: authenticated ? username : nil, secrets: updated)
            onSave(saved); dismiss()
        } catch IdentityError.invalidHost { errorKey = "identity.error.host" }
        catch IdentityError.invalidCredentials { errorKey = "identity.error.credentials" }
        catch IdentityError.invalidHeaders { errorKey = "identity.error.headers" }
        catch { errorKey = "error.storage" }
    }
    static func parseHeaders(_ source: String) throws -> [String: String] {
        var headers: [String: String] = [:]
        for line in source.split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":") else { throw IdentityError.invalidHeaders }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !headers.keys.contains(where: { $0.lowercased() == key.lowercased() }) else { throw IdentityError.invalidHeaders }
            headers[key] = value
        }
        try IdentityStore.validateHeaders(headers)
        return headers
    }
}

/// Existing credentials are unavailable until the entire vault read succeeds.
/// The same gate protects both the Save button and its write payload.
@MainActor struct IdentityEditorCredentials {
    private var originalSecrets: IdentitySecrets?
    private(set) var loadFailed = false
    var headers = ""
    var isLoaded: Bool { originalSecrets != nil }

    init() {}

    mutating func load(store: IdentityStore, identityID: UUID?) throws {
        guard !isLoaded else { return }
        do {
            let secrets = try identityID.map { try store.secrets(for: $0) } ?? IdentitySecrets()
            originalSecrets = secrets
            headers = secrets.headers.keys.sorted().map { "\($0): \(secrets.headers[$0] ?? "")" }.joined(separator: "\n")
            loadFailed = false
        } catch {
            loadFailed = true
            throw error
        }
    }

    func updatedSecrets(authenticated: Bool, username: String, apiKey: String, originalUsername: String?) throws -> IdentitySecrets {
        guard let originalSecrets else { throw NativeAPIError.storage }
        let effectiveUsername = authenticated ? username.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty : nil
        var updated = originalSecrets
        updated.apiKey = effectiveUsername == nil ? nil : (apiKey.nilIfEmpty ?? originalSecrets.apiKey)
        updated.headers = try IdentityEditor.parseHeaders(headers)
        // Match IdentityStore's effective username and key, not draft text.
        // Header-only edits and unchanged guests keep their current clearance;
        // sign-out and actual credential changes invalidate it.
        if effectiveUsername != originalUsername || updated.apiKey != originalSecrets.apiKey {
            updated.clearCloudflareCookies()
        }
        return updated
    }
}
