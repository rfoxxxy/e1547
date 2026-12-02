import SwiftUI

struct FavoritesView: View {
    let session: AccountSession
    @State private var model: PostsModel?
    @State private var query = ""
    @State private var searchViewport = NativePostSearchViewport()
    @State private var addedOrder = true
    @State private var blacklist = false
    @State private var configuredIdentity: Identity?
    @State private var favoritesRevision: UUID?
    @NativePreferenceStorage("posts.tileWidth") private var tileWidth = 140.0
    @NativePreferenceStorage("appearance.theme") private var themeValue = AppTheme.system.rawValue
    var body: some View {
        postsSurface
        .navigationTitle("tab.favorites")
        .modifier(NativePostSearch(text: $query, session: session, model: model, tileWidth: $tileWidth,
                                  theme: AppTheme(rawValue: themeValue) ?? .system, viewport: searchViewport) { model?.search($0) })
        .environment(\.postQueryEditing, PostQueryEditing(current: { query }, apply: { query = $0; model?.search($0) }))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("favorites.addedOrder", isOn: $addedOrder)
                    Button("blacklist.temporary", systemImage: "eye.slash") { blacklist = true }
                } label: { Image(systemName: "line.3.horizontal.decrease").accessibilityLabel("posts.options") }
            }
        }
        .sheet(isPresented: $blacklist) { if let model { TemporaryBlacklistView(model: model) } }
        .onChange(of: addedOrder) {
            query = SearchExpression(raw: query).setting("order", to: addedOrder ? "fav" : "new").raw
            model?.search(query)
        }
        .onChange(of: session.preferences.blacklist) { model?.updateBlacklist(session.preferences.blacklist) }
        .task { configure() }
        .onAppear { refreshFavorites() }
        .onChange(of: session.api?.postMutations.favoriteRevision) { refreshFavorites() }
        .onChange(of: session.state) { configure() }
        .onChange(of: session.generation) { model?.cancel(); model = nil; configure() }
    }
    private var postsSurface: some View {
        Group {
            if session.identity?.username == nil {
                ContentUnavailableView("favorites.guest.title", systemImage: "person.crop.circle.badge.questionmark", description: Text("favorites.guest.help"))
            } else if let model, model.sessionID == session.generation, session.state == .ready, let cache = session.mediaCache {
                PostCollectionContent(model: model, session: session, cache: cache, tileWidth: tileWidth, searchViewport: searchViewport,
                                      refreshNotes: true)
                    .postVisitTracking(model: model, session: session)
            } else { SessionReadinessView(session: session) }
        }
    }

    private func configure() {
        guard session.state == .ready, let api = session.api, let name = session.identity?.username,
              model?.sessionID != session.generation else { return }
        if configuredIdentity != session.identity {
            query = "fav:\(name) order:\(addedOrder ? "fav" : "new")"
            configuredIdentity = session.identity
        }
        favoritesRevision = api.postMutations.favoriteRevision
        let model = PostsModel(service: api, sessionID: session.generation, query: query,
                               blacklist: session.preferences.blacklist, limit: session.preferences.pageSize, favoriteBypass: true)
        self.model = model; model.loadMore()
    }
    private func refreshFavorites() {
        guard session.state == .ready, let api = session.api, let model,
              model.sessionID == session.generation,
              favoritesRevision != api.postMutations.favoriteRevision else { return }
        favoritesRevision = api.postMutations.favoriteRevision
        model.search(query)
    }
}
