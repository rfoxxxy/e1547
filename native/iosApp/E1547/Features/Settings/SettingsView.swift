import SwiftUI

struct SettingsView: View {
    @Environment(\.scenePhase) private var scenePhase
    let session: AccountSession
    @NativePreferenceStorage("appearance.theme") private var theme = AppTheme.system.rawValue
    @NativePreferenceStorage("posts.layout") private var layout = "grid"
    @NativePreferenceStorage("posts.tileWidth") private var tileWidth = 140.0
    @NativePreferenceStorage("posts.showInfo") private var showInfo = true
    @NativePreferenceStorage("posts.upvoteFavorites") private var upvote = false
    @NativePreferenceStorage("follows.unseenOnly") private var unseenOnly = false
    @NativePreferenceStorage("media.muted") private var muted = true
    @NativePreferenceStorage("media.quality.height") private var quality = 0
    @NativePreferenceStorage("updates.beta") private var beta = false
    @NativePreferenceStorage("diagnostics.verbose") private var verbose = false
    @NativePreferenceStorage("developer.enabled") private var developer = false
    @State private var cache = AppImageCache.shared
    var body: some View {
        Form {
            appearance
            media
            Section {
                NavigationLink("settings.accountPreferences") { AccountPreferencesView(session: session) }
                Toggle("follow.unseenOnly", isOn: $unseenOnly)
            }
            HistorySettings(session: session)
            Section { NavigationLink("privacy.title") { PrivacySettingsView(lock: AppServices.shared.lock) } }
            Section { Text("follow.backgroundHelp").foregroundStyle(.secondary) } header: { Text("route.subscriptions") }
            cacheSettings
            Section { NavigationLink("backup.title") { BackupView(session: session) } }
            diagnostics
            Section {
                Toggle("settings.betaReleases", isOn: $beta)
                Text("settings.updatesUnconfigured").foregroundStyle(.secondary)
            } header: { Text("settings.updates") }
        }
        .navigationTitle("route.settings")
        .task { await cache.measure() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await cache.measure() } }
        }
        .onChange(of: verbose) { Task { await AppServices.shared.diagnostics.setVerbose(verbose) } }
    }
    private var appearance: some View {
        Section("appearance.title") {
            Picker("appearance.theme", selection: $theme) { ForEach(AppTheme.allCases) { Text($0.title).tag($0.rawValue) } }
            Picker("posts.layout", selection: $layout) {
                Text("posts.layout.grid").tag("grid"); Text("posts.layout.masonry").tag("masonry"); Text("posts.layout.comic").tag("comic")
            }
            VStack(alignment: .leading) { Text("posts.density"); Slider(value: $tileWidth, in: 80...240, step: 20).accessibilityLabel("posts.density").accessibilityValue(Text("settings.tileWidth \(Int(tileWidth))")) }
            Toggle("posts.showInfo", isOn: $showInfo)
            Toggle("post.favorite.upvote", isOn: $upvote)
        }
    }
    private var media: some View {
        Section("media.settings") {
            Toggle("media.muteByDefault", isOn: $muted)
            Picker("media.quality", selection: $quality) {
                Text("settings.quality.source").tag(0)
                ForEach(Array(Set([240, 360, 480, 720, 1080, 1440, 2160, quality])).filter { $0 > 0 }.sorted(), id: \.self) { Text("settings.quality.height \($0)").tag($0) }
            }
            Text("settings.photosDestination").foregroundStyle(.secondary)
        }
    }
    private var cacheSettings: some View {
        Section {
            LabeledContent("cache.disk") {
                if cache.isBusy {
                    Text(cache.isClearing ? LocalizedStringKey("cache.clearing") : "storage.calculating")
                } else if let bytes = cache.diskBytes {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file))
                } else {
                    Text("storage.unavailable")
                }
            }
            .accessibilityIdentifier("settings.cache.disk")
            LabeledContent("cache.memory", value: ByteCountFormatter.string(fromByteCount: Int64(cache.memoryBytes), countStyle: .memory))
            Button(cache.clearFailed ? LocalizedStringKey("cache.retryClear") : "cache.clear") {
                Task { await cache.clear() }
            }.disabled(cache.isBusy)
            if cache.isClearing { ProgressView("cache.clearing") }
            if cache.isMeasuring { ProgressView("storage.calculating") }
            if cache.clearFailed {
                Text("cache.clearFailed").foregroundStyle(.secondary)
            }
            if cache.measurementFailed || (cache.diskBytes == nil && !cache.isBusy) {
                if cache.measurementFailed { Text("cache.failed").foregroundStyle(.secondary) }
                Button("action.retry") { Task { await cache.measure() } }.disabled(cache.isBusy)
            }
        } header: { Text("cache.title") } footer: { Text("cache.allAccountsHelp") }
    }
    private var diagnostics: some View {
        Section {
            NavigationLink("settings.diagnostics") { DiagnosticsView(diagnostics: AppServices.shared.diagnostics) }
            Toggle("settings.verboseLogs", isOn: $verbose)
            if developer {
                Toggle("settings.developer", isOn: $developer)
                #if DEBUG
                NavigationLink("probe.title") { ProbeView() }
                #endif
            }
        } header: { Text("settings.diagnostics") }
    }
}

private struct AccountPreferencesView: View {
    @Environment(\.dismiss) private var dismiss
    let session: AccountSession
    @State private var identity: Identity?
    @State private var home = ""
    @State private var pageSize = ""
    @State private var useServer = true
    @State private var error: NativeAPIError?
    private var valid: Bool { useServer || Int(pageSize).map { (1...320).contains($0) } == true }
    var body: some View {
        Form {
            Section {
                TextField("settings.homeQuery", text: $home, axis: .vertical).textInputAutocapitalization(.never).autocorrectionDisabled()
            } footer: { Text("settings.homeQuery.help") }
            Section {
                Toggle("settings.pageSize.server", isOn: $useServer)
                if !useServer { TextField("settings.pageSize", text: $pageSize).keyboardType(.numberPad) }
                if !valid { Text("settings.pageSize.invalid").foregroundStyle(.secondary) }
            } footer: { Text("settings.pageSize.help") }
            if let error { Text(error.message).foregroundStyle(.secondary) }
        }
        .navigationTitle("settings.accountPreferences")
        .flowFooter { FlowActionButton(title: "action.save", action: save).disabled(!valid || identity == nil) }
        .task { load() }
        .onChange(of: session.identity) { load() }
    }
    private func load() {
        identity = session.identity
        home = session.preferences.homeQuery; pageSize = String(session.preferences.pageSize)
        guard let identity else { return }
        do { useServer = try session.identityStore.pageSizeOverride(for: identity.id) == nil }
        catch { self.error = .storage }
    }
    private func save() {
        guard let identity, identity == session.identity, valid else { return }
        do {
            try session.identityStore.saveBrowsingPreferences(homeQuery: home, pageSizeOverride: useServer ? nil : Int(pageSize), for: identity.id)
            session.reloadLocalState(); error = nil; dismiss()
        } catch { self.error = error as? NativeAPIError ?? .storage }
    }
}
