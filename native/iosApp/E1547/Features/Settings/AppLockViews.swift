import SwiftUI

struct AppLockGateView: View {
    let lock: AppLockController
    @State private var pin = ""
    @FocusState private var focused: Bool
    @AppStorage("appearance.theme") private var theme = AppTheme.system.rawValue
    private var biometricTitle: LocalizedStringKey {
        switch lock.biometry { case .faceID: "privacy.useFaceID"; case .touchID: "privacy.useTouchID"; case .none: "privacy.useDeviceAuthentication" }
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Image("BrandIcon").resizable().frame(width: 80, height: 80).clipShape(.rect(cornerRadius: 18))
                    Text("privacy.locked").font(.title2.weight(.semibold))
                    if lock.hasPIN {
                        SecureField("privacy.pin", text: $pin).textContentType(.password).keyboardType(.numberPad)
                            .textFieldStyle(.roundedBorder).focused($focused).onSubmit { unlock() }
                            .accessibilityIdentifier("lock.pin")
                    }
                    if let error = lock.error { Text(error.message).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                    if !lock.storageLoaded { Button("action.retry") { lock.reloadStorage() } }
                    if lock.biometricEnabled, !lock.biometricAvailable {
                        Text("privacy.biometry.unavailable").foregroundStyle(.secondary)
                        Link("privacy.openSettings", destination: URL(string: UIApplication.openSettingsURLString)!)
                    }
                    if lock.authenticating { ProgressView("privacy.authenticating") }
                }.frame(maxWidth: 440).padding(32).frame(maxWidth: .infinity)
            }
            .localSelectionBar(visible: lock.hasPIN || lock.biometricEnabled) {
                VStack(spacing: 12) {
                    if lock.hasPIN { FlowActionButton(title: "privacy.unlock", action: unlock).disabled(pin.isEmpty || lock.authenticating).accessibilityIdentifier("lock.unlock") }
                    if lock.biometricEnabled {
                        FlowActionButton(title: biometricTitle, primary: !lock.hasPIN) { Task { await lock.unlockWithDevice() } }
                            .disabled(lock.authenticating || !lock.biometricAvailable)
                    }
                }.frame(maxWidth: 440).frame(maxWidth: .infinity)
            }
            .navigationBarTitleDisplayMode(.inline)
            .task(id: lock.lockCycle) { if !lock.isUnlocked, lock.hasPIN, !lock.biometricEnabled { focused = true } }
            .onChange(of: lock.isUnlocked) { if lock.isUnlocked { pin = ""; focused = false } }
        }
        .preferredColorScheme((AppTheme(rawValue: theme) ?? .system).colorScheme)
        .tint((AppTheme(rawValue: theme) ?? .system).tint)
    }
    private func unlock() { let value = pin; Task { await lock.unlock(pin: value); pin = "" } }
}

struct PrivacySettingsView: View {
    let lock: AppLockController
    @State private var setup = false
    @State private var error: AppLockError?
    var body: some View {
        Form {
            Section {
                Toggle("privacy.hideSwitcher", isOn: Binding(get: { lock.hideInSwitcher }, set: { lock.setHideInSwitcher($0) }))
            } footer: { Text("privacy.hideSwitcher.help") }
            Section {
                if lock.hasPIN {
                    Button("privacy.changePIN") { setup = true }
                    Button("privacy.removePIN", role: .destructive) { do { try lock.removePIN() } catch { self.error = error as? AppLockError ?? .storage } }
                } else { Button("privacy.setPIN") { setup = true } }
                Toggle("privacy.deviceAuthentication", isOn: Binding(get: { lock.biometricEnabled }, set: { value in
                    do { try lock.setBiometricEnabled(value); error = nil } catch { self.error = error as? AppLockError ?? .authentication }
                })).disabled(!lock.biometricAvailable && !lock.biometricEnabled)
            } footer: { Text("privacy.lock.help") }
            if let error { Text(error.message).foregroundStyle(.red) }
        }
        .navigationTitle("privacy.title")
        .sheet(isPresented: $setup) { PINSetupView(lock: lock) }
        .task { lock.refreshCapabilities() }
    }
}

private struct PINSetupView: View {
    let lock: AppLockController
    @State private var pin = ""
    @State private var confirmation = ""
    @State private var saving = false
    @State private var error: AppLockError?
    @State private var operation: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                SecureField("privacy.pin.new", text: $pin).keyboardType(.numberPad).textContentType(.newPassword)
                SecureField("privacy.pin.confirm", text: $confirmation).keyboardType(.numberPad).textContentType(.newPassword)
                if saving { ProgressView() }
                if let error { Text(error.message).foregroundStyle(.red) }
            }
            .disabled(saving)
            .navigationTitle("privacy.setPIN")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("action.cancel") { operation?.cancel(); dismiss() } } }
            .flowFooter { FlowActionButton(title: "action.save", action: save).disabled(saving || pin.isEmpty || confirmation.isEmpty) }
            .onDisappear { operation?.cancel() }
        }
    }
    private func save() {
        saving = true; error = nil
        operation = Task {
            do { try await lock.setPIN(pin, confirmation: confirmation); dismiss() }
            catch is CancellationError { }
            catch { self.error = error as? AppLockError ?? .storage }
            saving = false
        }
    }
}
