import SwiftUI
import Kingfisher

struct AccountView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance.theme") private var themeValue = AppTheme.system.rawValue
    let store: IdentityStore
    let session: AccountSession
    @State private var adding = false
    @State private var editing: Identity?
    @State private var removing: Identity?
    @State private var challenge = false
    @State private var storageError = false

    var body: some View {
        NativeRouteStack(session: session) {
            List {
                if let active = store.active {
                    Section {
                        HStack(spacing: 12) {
                            if let url = session.avatarURL, let cache = session.mediaCache {
                                cache.image(url).resizable().aspectRatio(contentMode: .fill).frame(width: 44, height: 44).clipShape(Circle())
                            } else { Image(systemName: "person.crop.circle.fill").font(.largeTitle).foregroundStyle(.secondary) }
                            VStack(alignment: .leading) {
                                Text(active.displayName).font(.headline)
                                Text(active.host).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        AccountStatusView(session: session, challenge: { challenge = true })
                        if let profile = session.profile {
                            NavigationLink(value: AppRoute.profile(profile.name)) { Label("route.profile", systemImage: "person") }
                            if let level = profile.levelName { LabeledContent("identity.level", value: level) }
                        }
                    }
                }
                ForEach(hosts, id: \.self) { host in
                    Section(host) {
                        ForEach(store.identities.filter { $0.host == host }) { identity in
                            Button {
                                if store.activate(identity.id) { session.activate(identity) }
                            } label: {
                                HStack {
                                    Text(identity.displayName).foregroundStyle(.primary)
                                    Spacer()
                                    if identity.id == store.activeID { Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("identity.active") }
                                }
                            }
                            .accessibilityIdentifier("identity.row." + identity.id.uuidString)
                            .contextMenu {
                                Button("identity.edit", systemImage: "pencil") { editing = identity }
                                Button("identity.remove", systemImage: "trash", role: .destructive) { removing = identity }
                            }
                            .swipeActions {
                                Button("identity.remove", role: .destructive) { removing = identity }
                                Button("identity.edit") { editing = identity }.tint((AppTheme(rawValue: themeValue) ?? .system).tint)
                            }
                        }
                    }
                }
                Section { Button("identity.add", systemImage: "person.badge.plus") { adding = true } }
                Section {
                    NavigationLink(value: AppRoute.settings) { Label("route.settings", systemImage: "gearshape") }
                    NavigationLink(value: AppRoute.blacklist) { Label("route.blacklist", systemImage: "line.3.horizontal.decrease.circle") }
                    NavigationLink(value: AppRoute.about) { Label("route.about", systemImage: "info.circle") }
                }
            }
            .navigationTitle("identity.accounts")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("action.done") { dismiss() }.font(.headline).controlSize(.large).frame(minHeight: 44) } }
            .sheet(isPresented: $adding) { IdentityEditor(store: store) { if store.activate($0.id) { session.activate($0) } } }
            .sheet(item: $editing) { identity in IdentityEditor(store: store, identity: identity) { if store.activeID == $0.id { session.activate($0) } } }
            .sheet(isPresented: $challenge) { if let identity = store.active { ChallengeView(identity: identity, session: session) } }
            .confirmationDialog("identity.remove.confirm", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
                Button("identity.remove", role: .destructive) {
                    guard let removing else { return }
                    do {
                        try store.remove(removing)
                        if session.identity?.id == removing.id, let active = store.active { session.activate(active) }
                    } catch { storageError = true }
                    self.removing = nil
                }
            }
            .alert("error.storage", isPresented: $storageError) { Button("action.ok", role: .cancel) {} }
        }
    }
    private var hosts: [String] { Array(Set(store.identities.map(\.host))).sorted() }
}

struct AccountStatusView: View {
    let session: AccountSession
    let challenge: () -> Void
    var body: some View {
        switch session.state {
        case .idle: EmptyView()
        case .loading: ProgressView("account.loading")
        case .ready: Label("account.ready", systemImage: "checkmark.circle").foregroundStyle(.secondary)
        case .challenge:
            VStack(alignment: .leading, spacing: 8) {
                Text("challenge.required").foregroundStyle(.secondary)
                Button("challenge.open", action: challenge)
            }
        case .failed(let error):
            VStack(alignment: .leading, spacing: 8) {
                Text(error.message).foregroundStyle(.secondary)
                Button("action.retry") { session.refresh() }
            }
        }
    }
}

extension NativeAPIError {
    var message: LocalizedStringKey {
        switch self {
        case .authentication: "error.authentication"
        case .http(let code) where code == 403: "error.forbidden"
        case .http(let code) where code == 404: "error.notFound"
        case .rateLimited: "error.rateLimited"
        case .challenge: "challenge.required"
        case .invalidPayload: "error.response"
        case .validation: "error.validation"
        case .storage: "error.storage"
        default: "error.network"
        }
    }
}
