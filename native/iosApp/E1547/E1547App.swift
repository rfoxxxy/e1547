import SwiftUI

@main
struct E1547App: App {
    init() {
        let services = AppServices.shared
        _navigation = State(initialValue: AppNavigation(defaults: services.defaults, isUnlocked: services.lock.isUnlocked, unlockProvider: { services.lock.isUnlocked }))
        _ = services.privacy
        if services.backgroundEnabled { FollowRefresh.register(); FollowNotifications.shared.register() }
        Task { await services.diagnostics.record(.info, source: "app", event: "app.started") }
    }
    @State private var store: IdentityStore?
    @State private var session: AccountSession?
    @State private var navigation: AppNavigation
    @Environment(\.scenePhase) private var scenePhase
    @State private var failed = false
    var body: some Scene {
        WindowGroup {
            Group {
                if let store, let session { AppShell(store: store, session: session, navigation: navigation) }
                else if failed {
                    ContentUnavailableView {
                        Label("error.storage.title", systemImage: "externaldrive.badge.exclamationmark")
                    } description: { Text("error.storage") } actions: { Button("action.retry", action: load) }
                } else { ProgressView().task { load() } }
            }
            .opacity(AppServices.shared.lock.isUnlocked ? 1 : 0)
            .allowsHitTesting(AppServices.shared.lock.isUnlocked)
            .accessibilityHidden(!AppServices.shared.lock.isUnlocked)
            .background { PrivacySceneAttachment(coordinator: AppServices.shared.privacy).frame(width: 0, height: 0) }
            .defaultAppStorage(AppServices.shared.defaults)
            .onChange(of: AppServices.shared.lock.isUnlocked) { navigation.isUnlocked = AppServices.shared.lock.isUnlocked }
            .onChange(of: scenePhase) {
                if scenePhase == .background { Task { try? await AppServices.shared.diagnostics.flush() } }
            }
            .alert("settings.saveFailed", isPresented: Binding(get: { AppServices.shared.preferenceError }, set: { if !$0 { AppServices.shared.clearPreferenceError() } })) {
                Button("action.ok", role: .cancel) { AppServices.shared.clearPreferenceError() }
            }
            .onOpenURL { navigation.receive($0) }
        }
    }
    private func load() {
        do {
            let loaded = try AppServices.shared.store()
            store = loaded; session = AccountSession(store: loaded); failed = false
            if AppServices.shared.backgroundEnabled { FollowRefresh.schedule(store: loaded) }
        } catch { failed = true }
    }
}
