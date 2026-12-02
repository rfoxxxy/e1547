import SwiftUI

struct ForumView: View {
    let session: AccountSession
    @State private var title: String
    @State private var category: String
    @State private var order: String
    @State private var sticky: String
    @State private var locked: String
    @State private var hideTagEditing = true
    @State private var filters = false
    @State private var filterDraft = FilterDraft()
    private struct FilterDraft {
        var title = ""
        var category = ""
        var order = "sticky"
        var sticky = ""
        var locked = ""
    }
    @State private var model: CommunityListModel<NativeTopic>?
    @State private var owner: UUID?
    @State private var submittedQuery: [String: String] = [:]
    init(session: AccountSession, query: RouteQuery = RouteQuery()) {
        self.session = session
        _title = State(initialValue: query.values["search[title_matches]"] ?? "")
        _category = State(initialValue: query.values["search[category_id]"] ?? "")
        _order = State(initialValue: query.values["search[order]"] ?? "sticky")
        _sticky = State(initialValue: query.values["search[is_sticky]"] ?? "")
        _locked = State(initialValue: query.values["search[is_locked]"] ?? "")
    }
    private var listSurface: some View {
        Group {
            if let model, owner == session.generation, session.state == .ready {
                List {
                    ForEach(model.visible) { topic in
                        NativeCollectionLink(route: AppRoute.topic(topic.id)) {
                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    Text(topic.title).font(.headline)
                                    if topic.sticky { Image(systemName: "pin.fill").accessibilityLabel("forum.sticky") }
                                    if topic.locked { Image(systemName: "lock.fill").accessibilityLabel("forum.locked") }
                                    if topic.hidden { Image(systemName: "eye.slash").accessibilityLabel("community.hidden") }
                                }
                                HStack { Text(topic.creatorName); Spacer(); AppQuantityText(.forumReplies, count: topic.responseCount) }.font(.caption).foregroundStyle(.secondary)
                                Text(NativeTimestamp.display(topic.updatedAt ?? topic.createdAt)).font(.caption2).foregroundStyle(.secondary)
                            }.padding(.vertical, 4)
                        }
                    }
                    CommunityListStatus(model: model)
                }.refreshable { await model.refresh() }
                    .onChange(of: model.error) { if model.error == .challenge { session.requireChallenge() } }
                    .onChange(of: model.loading) {
                        guard !model.loading, model.error == nil, owner == session.generation, let identity = session.identity else { return }
                        let request = HistoryRequest(link: HistoryRequest.relativeLink(path: "/forum_topics", query: submittedQuery), category: .searches, type: .topics,
                            subtitle: HistoryRequest.subtitle(model.visible.map { ("/forum_topics/\($0.id)", $0.title) }))
                        session.identityStore.activity.record(request, identityID: identity.id)
                    }
            } else { SessionReadinessView(session: session) }
        }
    }
    var body: some View {
        listSurface
        .navigationTitle("route.forum")
        .nativeContextSearch(text: $title, session: session, prompt: "forum.search") { configure(force: true) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("search.filters", systemImage: "slider.horizontal.3") {
                        filterDraft = FilterDraft(title: title, category: category, order: order, sticky: sticky, locked: locked)
                        #if DEBUG
                        print("[ForumView] filters_open: snapshot=true")
                        #endif
                        filters = true
                    }
                    Toggle("forum.hideTagEditing", isOn: $hideTagEditing)
                } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("forum.options") }
            }
        }
        .sheet(isPresented: $filters, onDismiss: {
            #if DEBUG
            print("[ForumView] filters_dismissed")
            #endif
        }) { filterForm }
        .task { configure() }
        .onDisappear { model?.pauseLoading() }
        .onChange(of: hideTagEditing) {
            let hide = hideTagEditing
            model?.permits = { !hide || $0.categoryID != 2 }
            if model?.visible.isEmpty == true { model?.loadMore() }
        }
        .onChange(of: session.api?.community.revision) { Task { await model?.refresh() } }
        .onChange(of: session.state) { configure() }
        .onChange(of: session.generation) { model?.cancel(); model = nil; configure() }
    }
    private var filterForm: some View {
        NavigationStack {
            Form {
                TextField("forum.search", text: $filterDraft.title)
                Picker("forum.category", selection: $filterDraft.category) {
                    Text("filter.all").tag("")
                    Text("forum.category.1").tag("1")
                    Text("forum.category.11").tag("11")
                    Text("forum.category.10").tag("10")
                    Text("forum.category.2").tag("2")
                    Text("forum.category.3").tag("3")
                    Text("forum.category.5").tag("5")
                    Text("forum.category.9").tag("9")
                }
                Picker("search.order", selection: $filterDraft.order) {
                    Text("filter.default").tag("sticky"); Text("community.newest").tag("id_desc"); Text("community.oldest").tag("id_asc")
                }
                Picker("forum.sticky", selection: $filterDraft.sticky) { Text("filter.all").tag(""); Text("filter.yes").tag("true"); Text("filter.no").tag("false") }
                Picker("forum.locked", selection: $filterDraft.locked) { Text("filter.all").tag(""); Text("filter.yes").tag("true"); Text("filter.no").tag("false") }
            }
            .navigationTitle("search.filters")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("action.cancel") {
                #if DEBUG
                print("[ForumView] filters_cancel: draft_discarded=true")
                #endif
                filters = false
            } } }
            .flowFooter { FlowActionButton(title: "route.search") {
                title = filterDraft.title; category = filterDraft.category; order = filterDraft.order
                sticky = filterDraft.sticky; locked = filterDraft.locked
                #if DEBUG
                print("[ForumView] filters_commit")
                #endif
                filters = false; configure(force: true)
            } }
        }
    }
    private func configure(force: Bool = false) {
        guard session.state == .ready, let api = session.api, force || owner != session.generation else { return }
        owner = session.generation; model?.cancel()
        let query = ["search[title_matches]": title, "search[category_id]": category, "search[order]": order,
                     "search[is_sticky]": sticky, "search[is_locked]": locked].filter { !$0.value.isEmpty }
        let limit = session.preferences.pageSize, hide = hideTagEditing
        submittedQuery = query
        let created = CommunityListModel<NativeTopic>(fetch: { try await api.topics(page: $0, limit: limit, query: query) },
                                                      permits: { !hide || $0.categoryID != 2 })
        model = created; created.loadMore()
    }
}
