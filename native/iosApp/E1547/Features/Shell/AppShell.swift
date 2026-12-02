import SwiftUI

struct AppShell: View {
    let store: IdentityStore
    let session: AccountSession
    @Bindable var navigation: AppNavigation
    @AppStorage("onboarding.complete") private var onboardingComplete = false
    @AppStorage("appearance.theme") private var themeValue = AppTheme.system.rawValue
    @State private var accounts = false
    @State private var challenge = false
    @Environment(\.scenePhase) private var scenePhase
    private var theme: AppTheme { AppTheme(rawValue: themeValue) ?? .system }

    var body: some View {
        observedShell
        .onChange(of: store.activeID) { navigation.resetPaths(); consumePending() }
        .onChange(of: store.restoreRevision) {
            navigation.resetPaths(); navigation.postEditor = nil; navigation.clearPending()
            NotificationInbox.shared.clear(); accounts = false; challenge = false
        }
        .onChange(of: navigation.isUnlocked) { consumePending() }
        .onChange(of: onboardingComplete) { consumePending() }
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.tint)
        .onChange(of: session.state) { store.tasks.configure(session: session) }
        .onChange(of: session.generation) { store.tasks.configure(session: session) }
        .onChange(of: scenePhase) { store.tasks.sceneChanged(scenePhase) }
        .task { store.tasks.sceneChanged(scenePhase); store.tasks.configure(session: session) }
    }
    private var observedShell: some View {
        presentedShell
        .task { if let active = store.active { session.activate(active) }; consumePending() }
        .onChange(of: navigation.pending) { consumePending() }
        .onChange(of: NotificationInbox.shared.intent) { consumePending() }
        .onChange(of: session.state) { consumePending() }
        .onChange(of: session.savedExpressions) { store.activity.changed() }
        .onChange(of: store.activity.revision) { session.reloadLocalState() }
        .onChange(of: store.identities) { store.activity.changed(); consumePending() }
    }
    private var presentedShell: some View {
        themedTabs
        .sheet(item: $navigation.postEditor) { request in
            PostEditorView(post: request.post, session: session).id(request.id)
        }
        .onChange(of: session.identity) {
            if let request = navigation.postEditor, request.identity != session.identity { navigation.postEditor = nil }
        }
        .sheet(isPresented: $accounts) { AccountView(store: store, session: session) }
        .sheet(isPresented: $challenge) { if let identity = store.active { ChallengeView(identity: identity, session: session) } }
    }
    private var themedTabs: some View {
        tabs
        .tabViewStyle(.sidebarAdaptable)
        .environment(\.nativeContentNavigation, NativeContentNavigation(
            open: { navigation.push($0) },
            editPost: { post in
                if let identity = session.identity { navigation.postEditor = PostEditorRequest(post: post, identity: identity) }
            }
        ))
        .opacity(onboardingComplete ? 1 : 0)
        .fullScreenCover(isPresented: Binding(get: { !onboardingComplete }, set: { if !$0 { onboardingComplete = true } })) {
            OnboardingView(store: store, session: session) { onboardingComplete = true; consumePending() }
                .interactiveDismissDisabled()
        }
        .scrollContentBackground(theme == .amoled || theme == .blue ? .hidden : .visible)
        .background(theme == .amoled ? Color.black : theme == .blue ? Color(red: 0.07, green: 0.13, blue: 0.21) : Color(uiColor: .systemBackground))
    }
    private var tabs: some View {
        TabView(selection: $navigation.tab) {
                    Tab("tab.browse", systemImage: "square.grid.2x2", value: AppTab.browse) {
                        NavigationStack(path: $navigation.browsePath) {
                            BrowseFeedsView(store: store, session: session)
                            .shellDestinations(store: store, session: session)
                            .toolbar { accountToolbar }
                        }
                    }
                    Tab("tab.follows", systemImage: "bell", value: AppTab.follows) {
                        NavigationStack(path: $navigation.followsPath) {
                            SubscriptionsView(session: session)
                            .navigationTitle("tab.follows")
                            .shellDestinations(store: store, session: session).toolbar { accountToolbar }
                        }
                    }
                    Tab("tab.favorites", systemImage: "heart", value: AppTab.favorites) {
                        NavigationStack(path: $navigation.favoritesPath) {
                            FavoritesView(session: session)
                                .navigationTitle("tab.favorites")
                                .shellDestinations(store: store, session: session).toolbar { accountToolbar }
                        }
                    }
                    Tab("tab.library", systemImage: "rectangle.stack", value: AppTab.library) {
                        NavigationStack(path: $navigation.libraryPath) {
                            LibraryView(session: session)
                            .navigationTitle("tab.library")
                            .shellDestinations(store: store, session: session).toolbar { accountToolbar }
                        }
                    }

                }
    }
    @ToolbarContentBuilder private var accountToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("identity.accounts", systemImage: "person.crop.circle") { accounts = true }
        }
    }
    private func consumePending() {
        navigation.consumeNotification(onboardingComplete: onboardingComplete, store: store, session: session)
        if NotificationInbox.shared.intent == nil { navigation.consume(onboardingComplete: onboardingComplete, identity: store.active) }
    }
}

private extension View {
    func shellDestinations(store: IdentityStore, session: AccountSession) -> some View {
        navigationDestination(for: AppRoute.self) { RouteView(route: $0, store: store, session: session) }
    }
}

struct ShellUnavailable: View {
    let title: LocalizedStringKey
    let symbol: String
    var body: some View {
        ContentUnavailableView { Label(title, systemImage: symbol) } description: { Text("shell.unavailable") }
    }
}

struct RouteView: View {
    let route: AppRoute
    let store: IdentityStore
    let session: AccountSession
    var body: some View {
        Group {
            switch route {
            case .settings: SettingsView(session: session)
            case .hot: PostsView(store: store, session: session, initialQuery: "order:rank", title: "route.hot", compactHeader: true)
            case .search(let query): PostsView(store: store, session: session, initialQuery: query, title: "route.search", compactHeader: true)
            case .post(let id): SinglePostView(id: id, session: session)
            case .gallery(let gallery):
                if let cache = session.mediaCache {
                    PostDetailView(initialPostID: gallery.initialPostID, model: gallery.model, cache: cache, session: session,
                                   zoomNamespace: gallery.zoomNamespace)
                        .environment(\.postQueryEditing, gallery.queryEditing)
                        .id(gallery.id)
                } else { SessionReadinessView(session: session) }
            case .relatedGallery(let gallery): RelatedGalleryView(route: gallery, session: session)
            case .pools: PoolsView(session: session)
            case .pool(let id): PoolView(id: id, session: session)
            case .poolLatest(let id): PoolView(id: id, session: session, initialNewest: true)
            case .subscriptions: SubscriptionsView(session: session)
            case .bookmarks: SubscriptionsView(session: session, bookmarks: true)
            case .timeline: TimelineView(session: session)
            case .history: HistoryView(session: session)
            case .tasks: TasksView(session: session)
            case .poolSearch(let query): PoolsView(session: session, initialQuery: query)
            case .forum: ForumView(session: session)
            case .forumSearch(let query): ForumView(session: session, query: query)
            case .topic(let id): TopicView(id: id, session: session)
            case .reply(let id): ReplyDestinationView(id: id, session: session)
            case .comments(let id): CommentsView(postID: id, session: session)
            case .wiki(let lookup): WikiView(lookup: lookup, session: session)
            case .tag(let tag): TagInfoView(tag: tag, session: session)
            case .report(let target): ReportForm(target: target, session: session)
            case .flag(let id): FlagForm(postID: id, session: session)
            case .about: AboutView()
            case .blacklist: BlacklistEditorView(session: session)
            case .profile(let name): UserProfileView(lookup: name, session: session)
            }
        }
        .navigationTitle(route.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

