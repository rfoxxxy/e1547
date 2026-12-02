import SwiftUI

struct BlacklistEditorView: View {
    let session: AccountSession
    @State private var text = ""
    @State private var owner: Identity?
    @State private var loaded = false
    @State private var working = false
    @State private var error: NativeAPIError?
    @State private var saved = false
    var body: some View {
        Form {
            Section { TextEditor(text: $text).frame(minHeight: 240).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityLabel("blacklist.rules") } footer: { Text("blacklist.editorHelp") }
            if session.identity?.username != nil {
                Section {
                    Button("blacklist.pull", systemImage: "arrow.down") { operation { try await session.pullBlacklist(); text = session.preferences.blacklist } }
                    Button("blacklist.push", systemImage: "arrow.up") { operation { try await session.updateBlacklist(text); saved = true } }
                } footer: { Text("blacklist.syncHelp") }
            }
            if working { ProgressView() }
            if saved { Label("blacklist.saved", systemImage: "checkmark") }
            if let error { Text(error.message).foregroundStyle(.red); if error == .challenge { SessionChallengeButton(session: session) } }
        }
        .navigationTitle("route.blacklist")
        .flowFooter { FlowActionButton(title: "action.save") { do { try session.saveLocalBlacklist(text); error = nil; saved = true } catch { self.error = .storage } }.disabled(working || owner != session.identity) }
        .task { if !loaded { text = session.preferences.blacklist; owner = session.identity; loaded = true } }
        .onChange(of: session.identity) { if owner != session.identity { text = session.preferences.blacklist; owner = session.identity; error = nil; saved = false } }
        .onChange(of: text) { saved = false }
    }
    private func operation(_ work: @escaping () async throws -> Void) {
        guard !working, owner == session.identity else { return }
        working = true; error = nil
        let owner = owner
        Task {
            do { try await work() }
            catch { if owner == session.identity { self.error = error as? NativeAPIError ?? .transport } }
            if owner == session.identity { working = false }
        }
    }
}
