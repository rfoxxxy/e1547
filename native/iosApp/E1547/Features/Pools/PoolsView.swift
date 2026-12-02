import SwiftUI

struct PoolsView: View {
    let session: AccountSession
    var initialQuery = RouteQuery()
    @State private var model: PoolsModel?
    @State private var generation: UUID?
    @State private var name = ""
    @State private var description = ""
    @State private var creator = ""
    @State private var activity = ""
    @State private var category = ""
    @State private var order = ""
    @State private var filters = false
    @State private var filterDraft = FilterDraft()
    @State private var gridWidth = 0.0
    @NativePreferenceStorage("posts.tileWidth") private var tileWidth = 140.0
    private struct FilterDraft {
        var name = ""
        var description = ""
        var creator = ""
        var activity = ""
        var category = ""
        var order = ""
    }
    private var currentModel: PoolsModel? {
        generation == session.generation && session.state == .ready ? model : nil
    }
    private var listSurface: some View {
        // Keep the scroll view alive while loading so navigation can lay out
        // its search drawer before the first frame of the push transition.
        ScrollView {
            if let model = currentModel {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top),
                                         count: PoolCovers.columns(width: gridWidth, tileWidth: tileWidth)), spacing: 8) {
                    ForEach(model.pools) { pool in
                        NativeCollectionLink(route: AppRoute.pool(pool.id)) {
                            PoolCard(pool: pool, cover: PoolCovers.cover(for: pool, posts: model.covers, blacklist: session.preferences.blacklist),
                                     cache: session.mediaCache)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 8)
                if let error = model.error {
                    VStack(spacing: 12) { Text(error.message); Button("action.retry") { model.loadMore() } }.padding()
                } else if model.hasMore, !model.pools.isEmpty {
                    ProgressView("pools.loading").frame(maxWidth: .infinity).padding()
                        .onAppear { model.loadMore() }
                }
            }
        }
        .onGeometryChange(for: Double.self) { $0.size.width } action: { gridWidth = $0 }
        .refreshable { await currentModel?.refresh() }
        .overlay {
            if let model = currentModel {
                if model.pools.isEmpty, model.isLoading {
                    ProgressView("pools.loading").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.pools.isEmpty, model.error == nil {
                    ContentUnavailableView.search(text: name)
                }
            } else { SessionReadinessView(session: session) }
        }
        .onChange(of: currentModel?.error) { if currentModel?.error == .challenge { session.requireChallenge() } }
        .onChange(of: currentModel?.isLoading) {
            if let model = currentModel, !model.isLoading, model.error == nil { recordSearch(model) }
        }
    }
    var body: some View {
        listSurface
        .navigationTitle("route.pools")
        .nativeContextSearch(text: $name, session: session, prompt: "pools.search") { configure(force: true) }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("search.filters", systemImage: "slider.horizontal.3") {
            filterDraft = FilterDraft(name: name, description: description, creator: creator,
                                      activity: activity, category: category, order: order)
            #if DEBUG
            print("[PoolsView] filters_open: snapshot=true")
            #endif
            filters = true
        } } }
        .sheet(isPresented: $filters, onDismiss: {
            #if DEBUG
            print("[PoolsView] filters_dismissed")
            #endif
        }) { filtersContent }
        .task {
            if generation == nil {
                name = initialQuery.values["search[name_matches]"] ?? ""
                description = initialQuery.values["search[description_matches]"] ?? ""
                creator = initialQuery.values["search[creator_name]"] ?? ""
                activity = initialQuery.values["search[is_active]"] ?? ""
                category = initialQuery.values["search[category]"] ?? ""
                order = initialQuery.values["search[order]"] ?? ""
            }
            configure()
        }
        .onChange(of: session.state) { configure() }
        .onChange(of: session.generation) { model?.cancel(); model = nil; configure() }
    }
    private var filtersContent: some View {
        NavigationStack {
            Form {
                TextField("pools.name", text: $filterDraft.name)
                TextField("pools.description", text: $filterDraft.description)
                TextField("pools.creator", text: $filterDraft.creator).textInputAutocapitalization(.never).autocorrectionDisabled()
                Picker("pools.activity", selection: $filterDraft.activity) {
                    Text("filter.all").tag(""); Text("pools.active").tag("true"); Text("pools.inactive").tag("false")
                }
                Picker("pools.category", selection: $filterDraft.category) {
                    Text("filter.all").tag(""); Text("pools.series").tag("series"); Text("pools.collection").tag("collection")
                }
                Picker("search.order", selection: $filterDraft.order) {
                    Text("filter.default").tag(""); Text("pools.name").tag("name")
                    Text("pools.created").tag("created_at"); Text("pools.updated").tag("updated_at"); Text("pools.count").tag("post_count")
                }
            }
            .navigationTitle("search.filters").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("action.cancel") {
                #if DEBUG
                print("[PoolsView] filters_cancel: draft_discarded=true")
                #endif
                filters = false
            } } }
            .flowFooter { FlowActionButton(title: "route.search") {
                name = filterDraft.name; description = filterDraft.description; creator = filterDraft.creator
                activity = filterDraft.activity; category = filterDraft.category; order = filterDraft.order
                #if DEBUG
                print("[PoolsView] filters_commit")
                #endif
                filters = false; search()
            } }
        }
    }
    private func recordSearch(_ model: PoolsModel) {
        guard generation == session.generation, let identity = session.identity, let api = session.api else { return }
        let owner = session.generation, pools = model.pools, query = model.query
        Task {
            // Thumbnails follow the cover rule: hidden first posts are fetched, then filtered like history.
            let ids = PoolCovers.thumbnailIDs(pools)
            let posts = ids.isEmpty ? [] : (try? await api.posts(page: 1, limit: ids.count, query: ["tags": PoolCovers.query(ids)]).posts) ?? []
            guard !Task.isCancelled, session.generation == owner, model.query == query else { return }
            let request = HistoryRequest(link: HistoryRequest.relativeLink(path: "/pools", query: query), category: .searches, type: .pools,
                subtitle: HistoryRequest.subtitle(pools.map { ("/pools/\($0.id)", $0.name.replacingOccurrences(of: "_", with: " ")) })).withThumbnails(posts, blacklist: session.preferences.blacklist)
            session.identityStore.activity.record(request, identityID: identity.id)
        }
    }
    private func configure(force: Bool = false) {
        guard session.state == .ready, let api = session.api, force || generation != session.generation else { return }
        model?.cancel()
        generation = session.generation; model = PoolsModel(service: api, covers: api); search()
    }
    private func search() {
        let fields = ["search[name_matches]": name, "search[description_matches]": description,
                      "search[creator_name]": creator, "search[is_active]": activity,
                      "search[category]": category, "search[order]": order]
        model?.search(fields.filter { !$0.value.isEmpty })
    }
}

struct PoolView: View {
    let id: Int64
    let session: AccountSession
    @State private var detail: PoolDetailModel
    @State private var comic = true
    @State private var info = false
    @State private var blacklist = false
    @State private var retry = UUID()
    @State private var search = ""
    @State private var searchViewport = NativePostSearchViewport()
    @NativePreferenceStorage("posts.tileWidth") private var tileWidth = 140.0
    @NativePreferenceStorage("appearance.theme") private var themeValue = AppTheme.system.rawValue
    private var queryEditing: PostQueryEditing {
        PostQueryEditing(current: { search }, apply: { value in
            guard model?.sessionID == session.generation else { return }
            search = value; searchViewport.reset(); model?.search(value)
        })
    }
    private var pool: NativePool? { detail.pool }
    private var model: PostsModel? { detail.posts }
    init(id: Int64, session: AccountSession, initialNewest: Bool = false) {
        self.id = id; self.session = session
        _detail = State(initialValue: PoolDetailModel(id: id, initialNewest: initialNewest))
    }
    var body: some View {
        postsSurface
        .modifier(NativePostSearch(text: $search, session: session, model: model, tileWidth: $tileWidth,
            theme: AppTheme(rawValue: themeValue) ?? .system, viewport: searchViewport) {
                model?.search($0)
            })
        .environment(\.postQueryEditing, queryEditing)
        .navigationTitle(pool?.name.replacingOccurrences(of: "_", with: " ") ?? String(localized: "route.pools"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("pool.info", systemImage: "info.circle") { info = true }.disabled(pool == nil)
                Menu {
                    Toggle("pool.comic", isOn: $comic)
                    Toggle("pool.serverOrder", isOn: Binding(get: { detail.poolOrder }, set: { setPoolOrder($0) }))
                    Button("blacklist.temporary", systemImage: "eye.slash") { blacklist = true }
                } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("posts.options") }
            }
        }
        .sheet(isPresented: $info) { if let pool { PoolInfoView(pool: pool, session: session) } }
        .sheet(isPresented: $blacklist) { if let model { TemporaryBlacklistView(model: model) } }
        .task(id: "\(session.generation)-\(session.state == .ready)-\(retry)") { await load() }
        .onChange(of: model?.query) { search = model?.query ?? "" }
        .onChange(of: session.preferences.blacklist) { model?.updateBlacklist(session.preferences.blacklist) }
        .onChange(of: session.generation) {
            if detail.generation != session.generation { detail.invalidate() }
            info = false; blacklist = false
        }
    }
    private var postsSurface: some View {
        Group {
            if session.state != .ready { SessionReadinessView(session: session) }
            else if let model, model.sessionID == session.generation, let cache = session.mediaCache {
                PostCollectionContent(model: model, session: session, cache: cache, comic: comic, tileWidth: tileWidth, searchViewport: searchViewport,
                                      refreshNotes: true)
                    .postVisitTracking(model: model, session: session, pool: pool)
            } else if let error = detail.error {
                ContentUnavailableView {
                    Label("pool.failed", systemImage: "exclamationmark.triangle")
                } description: { Text(error.message) } actions: { Button("action.retry") { retry = UUID() } }
            } else { ProgressView("pools.loading").frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
    }
    private func load() async {
        guard session.state == .ready, let api = session.api else { return }
        await detail.load(service: api, generation: session.generation, blacklist: session.preferences.blacklist, pageSize: session.preferences.pageSize)
    }
    private func setPoolOrder(_ value: Bool) {
        guard session.state == .ready, let api = session.api else { return }
        detail.setPoolOrder(value, service: api, generation: session.generation, blacklist: session.preferences.blacklist, pageSize: session.preferences.pageSize)
    }
}

private struct PoolInfoView: View {
    let pool: NativePool
    let session: AccountSession
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NativeRouteStack(session: session) {
            List {
                LabeledContent("pool.id", value: pool.id.formatted(.number.grouping(.never)))
                AppQuantityText(.poolPosts, count: pool.postCount)
                LabeledContent("pools.activity", value: String(localized: pool.active ? "pools.active" : "pools.inactive"))
                LabeledContent("pools.created", value: NativeTimestamp.display(pool.createdAt))
                if let updated = pool.updatedAt { LabeledContent("pools.updated", value: NativeTimestamp.display(updated)) }
                if !pool.description.isEmpty { NativeDTextContent(text: pool.description, session: session) }
            }
            .navigationTitle(pool.name.replacingOccurrences(of: "_", with: " "))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("action.done") { dismiss() } } }
        }
    }
}
