import SwiftUI
import Observation

@MainActor protocol UserProfileServing: PostServing {
    func user(lookup: String) async throws -> NativeUser
}
extension NativeAPI: UserProfileServing {}

/// Each section keeps its own loaded pages while this profile route remains in
/// the navigation stack, including when a child gallery temporarily covers it.
@MainActor @Observable final class UserProfileModel {
    let lookup: String
    private(set) var user: NativeUser?
    private(set) var favorites: PostsModel?
    private(set) var uploads: PostsModel?
    private(set) var error: NativeAPIError?
    private(set) var generation: UUID?
    private var request = UUID()
    init(lookup: String) { self.lookup = lookup }

    @discardableResult func load(service: any UserProfileServing, generation: UUID, section: String,
                                blacklist: String, pageSize: Int) async -> Bool {
        if self.generation != generation { invalidate(); self.generation = generation }
        guard user == nil || favorites == nil || uploads == nil else { return false }
        let request = UUID(); self.request = request; error = nil
        do {
            let value = try await service.user(lookup: lookup)
            try Task.checkCancellation()
            guard self.generation == generation, self.request == request else { return false }
            user = value
            favorites = PostsModel(service: service, sessionID: generation, query: "fav:\(value.name)", blacklist: blacklist, limit: pageSize)
            uploads = PostsModel(service: service, sessionID: generation, query: "user:\(value.name)", blacklist: blacklist, limit: pageSize)
            loadSection(section)
            return true
        } catch is CancellationError { return false }
        catch {
            guard !Task.isCancelled, self.generation == generation, self.request == request else { return false }
            self.error = error as? NativeAPIError ?? .transport
            return false
        }
    }
    func loadSection(_ section: String) {
        let model = section == "favorites" ? favorites : section == "uploads" ? uploads : nil
        guard let model, model.posts.isEmpty, !model.isLoading, model.hasMore, model.error == nil else { return }
        model.loadMore()
    }
    func invalidate() {
        request = UUID(); favorites?.cancel(); uploads?.cancel()
        favorites = nil; uploads = nil; user = nil; error = nil; generation = nil
    }
}

struct UserProfileView: View {
    let lookup: String
    let session: AccountSession
    @State private var detail: UserProfileModel
    @State private var tab = "favorites"
    @State private var retry = UUID()
    @State private var blockError = false
    @State private var favoritesSearch = ""
    @State private var uploadsSearch = ""
    @State private var favoritesViewport = NativePostSearchViewport()
    @State private var uploadsViewport = NativePostSearchViewport()
    @NativePreferenceStorage("posts.tileWidth") private var tileWidth = 140.0
    @NativePreferenceStorage("appearance.theme") private var themeValue = AppTheme.system.rawValue
    private var user: NativeUser? { detail.user }
    private var favorites: PostsModel? { detail.favorites }
    private var uploads: PostsModel? { detail.uploads }
    private var activeModel: PostsModel? { tab == "favorites" ? favorites : tab == "uploads" ? uploads : nil }
    private var activeQuery: Binding<String> { tab == "uploads" ? $uploadsSearch : $favoritesSearch }
    private var activeViewport: NativePostSearchViewport { tab == "uploads" ? uploadsViewport : favoritesViewport }
    init(lookup: String, session: AccountSession) {
        self.lookup = lookup; self.session = session
        _detail = State(initialValue: UserProfileModel(lookup: lookup))
    }
    var body: some View {
        let model = activeModel, query = activeQuery, viewport = activeViewport
        profileSurface
        .navigationTitle(user?.name ?? String(localized: "route.profile")).navigationBarTitleDisplayMode(.inline)
        .modifier(NativePostSearch(text: query, session: session, model: model, tileWidth: $tileWidth,
            theme: AppTheme(rawValue: themeValue) ?? .system, viewport: viewport,
            isActive: tab != "about") { value in
                guard model?.sessionID == session.generation, session.state == .ready else { return }
                model?.search(value)
            })
        .environment(\.postQueryEditing, PostQueryEditing(current: { query.wrappedValue }, apply: { value in
            guard model?.sessionID == session.generation, session.state == .ready else { return }
            query.wrappedValue = value; viewport.reset(); model?.search(value)
        }))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let user {
                    Menu {
                        Button("community.copyID", systemImage: "number") { UIPasteboard.general.string = String(user.id) }
                        if let base = session.identity.flatMap({ URL(string: $0.host) }) { Link("profile.openBrowser", destination: base.appending(path: "users/\(user.id)")) }
                        if session.identity?.username != nil {
                            NavigationLink(value: AppRoute.report(ReportTarget(kind: .user, id: user.id))) { Label("route.report", systemImage: "exclamationmark.bubble") }
                        }
                        Button(LocalizedStringKey(session.isBlocked("user:\(user.id)") ? "tag.unblock" : "tag.block"), systemImage: "hand.raised") {
                            let blocked = !session.isBlocked("user:\(user.id)")
                            Task {
                                do { try await session.setBlocked("user:\(user.id)", blocked: blocked) }
                                catch { blockError = true }
                            }
                        }.disabled(session.isUpdatingBlacklist)
                    } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("profile.actions") }
                }
            }
        }
        .alert("profile.blockFailed", isPresented: $blockError) { Button("action.ok", role: .cancel) {} }
        .task(id: "\(session.generation)-\(session.state == .ready)-\(retry)") { await load() }
        .onChange(of: tab) {
            detail.loadSection(tab)
            activeQuery.wrappedValue = activeModel?.query ?? ""
            activeViewport.restore()
        }
        .onChange(of: favorites?.query) { favoritesSearch = favorites?.query ?? "" }
        .onChange(of: uploads?.query) { uploadsSearch = uploads?.query ?? "" }
        .onChange(of: session.preferences.blacklist) {
            favorites?.updateBlacklist(session.preferences.blacklist); uploads?.updateBlacklist(session.preferences.blacklist)
        }
        .onChange(of: session.generation) {
            if detail.generation != session.generation {
                detail.invalidate(); favoritesSearch = ""; uploadsSearch = ""
                favoritesViewport.reset(); uploadsViewport.reset()
            }
        }
    }
    private var profileSurface: some View {
        Group {
            if session.state != .ready { SessionReadinessView(session: session) }
            else if let user, detail.generation == session.generation {
                VStack(spacing: 0) {
                    Picker("profile.section", selection: $tab) {
                        Text("tab.favorites").tag("favorites"); Text("profile.uploads").tag("uploads"); Text("profile.about").tag("about")
                    }.pickerStyle(.segmented).padding()
                    if tab == "about" { info(user) }
                    else if let model = activeModel, let cache = session.mediaCache {
                        PostCollectionContent(model: model, session: session, cache: cache, tileWidth: tileWidth, searchViewport: activeViewport)
                    }
                }
            } else if let error = detail.error {
                ContentUnavailableView { Label("profile.failed", systemImage: "person.crop.circle.badge.exclamationmark") }
                    description: { Text(error.message) } actions: { Button("action.retry") { retry = UUID() } }
            } else { ProgressView("community.loading").frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
    }
    private func info(_ user: NativeUser) -> some View {
        List {
            HStack { Spacer(); ProfileAvatar(user: user, session: session).frame(width: 88, height: 88); Spacer() }
            if let about = user.about, !about.isEmpty { Section("profile.about") { NativeDTextContent(text: about, session: session) } }
            if let artInfo = user.artInfo, !artInfo.isEmpty { Section("profile.commissions") { NativeDTextContent(text: artInfo, session: session) } }
            Section("profile.statistics") {
                LabeledContent("community.id", value: String(user.id))
                LabeledContent("profile.joined", value: NativeTimestamp.display(user.createdAt))
                LabeledContent("identity.level", value: user.level)
                LabeledContent("profile.uploads", value: user.uploadCount.formatted())
                LabeledContent("profile.edits", value: user.editCount.formatted())
                LabeledContent("tab.favorites", value: user.favoriteCount.formatted())
                LabeledContent("route.comments", value: user.commentCount.formatted())
                LabeledContent("route.forum", value: user.forumCount.formatted())
                ForEach(ProfileStats.rows(user), id: \.label) { stat in
                    LabeledContent(LocalizedStringKey(stat.label), value: stat.value)
                }
            }
        }
    }
    private func load() async {
        guard session.state == .ready, let api = session.api else { return }
        let generation = session.generation
        let loaded = await detail.load(service: api, generation: generation, section: tab,
                                       blacklist: session.preferences.blacklist, pageSize: session.preferences.pageSize)
        guard !Task.isCancelled, generation == session.generation else { return }
        if detail.error == .challenge { session.requireChallenge() }
        guard loaded, let value = detail.user else { return }
        favoritesSearch = favorites?.query ?? ""; uploadsSearch = uploads?.query ?? ""
        var avatar: Post?
        if let id = value.avatarID { avatar = try? await api.post(id: id) }
        guard !Task.isCancelled, generation == session.generation, let identity = session.identity else { return }
        let request = HistoryRequest(link: HistoryRequest.relativeLink(path: "/users/" + value.name), category: .items, type: .users)
            .withThumbnails(avatar.map { [$0] } ?? [], blacklist: session.preferences.blacklist)
        session.identityStore.activity.record(request, identityID: identity.id)
    }
}

struct ProfileAvatar: View {
    let user: NativeUser
    let session: AccountSession
    @State private var post: Post?
    @State private var owner: UUID?
    private var allowed: Bool {
        guard let post, !post.isDeleted else { return false }
        return BlacklistMatcher.deniers(for: post, rules: session.preferences.blacklist.components(separatedBy: .newlines)).isEmpty
    }
    var body: some View {
        Group {
            if allowed, owner == session.generation, session.state == .ready, let post, let cache = session.mediaCache,
               let url = AccountSession.avatarURL(post: post, profile: AccountProfile(id: user.id, name: user.name, avatarID: user.avatarID,
                 hasCroppedAvatar: user.hasCroppedAvatar, blacklist: nil, pageSize: nil, level: nil, levelName: user.level)) {
                cache.image(url).resizable().cancelOnDisappear(true).aspectRatio(contentMode: .fill)
            } else { Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary) }
        }.clipShape(Circle()).accessibilityLabel(Text("profile.avatar \(user.name)"))
            .task(id: "\(session.generation)-\(user.avatarID ?? 0)") {
                post = nil; owner = nil
                guard session.state == .ready, let id = user.avatarID, let api = session.api else { return }
                let generation = session.generation
                let value = try? await api.post(id: id)
                guard !Task.isCancelled, generation == session.generation else { return }
                post = value; owner = generation
            }
    }
}
