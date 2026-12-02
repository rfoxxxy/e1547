import SwiftUI

struct TimelineView: View {
    let session: AccountSession
    @State private var model: PostsModel?
    @State private var identity: Identity?
    @State private var groups: [[String]] = []
    @State private var showBlacklist = false
    @State private var query = ""
    @State private var viewport = NativePostSearchViewport()
    @NativePreferenceStorage("posts.tileWidth") private var tileWidth = 140.0
    @NativePreferenceStorage("appearance.theme") private var themeValue = AppTheme.system.rawValue
    var body: some View {
        let current = model
        postsSurface
        .navigationTitle("route.timeline")
        .modifier(NativePostSearch(text: $query, session: session, model: current, tileWidth: $tileWidth,
            theme: AppTheme(rawValue: themeValue) ?? .system, viewport: viewport,
            isActive: !groups.isEmpty) { value in
                guard current?.sessionID == session.generation, session.state == .ready else { return }
                current?.search(value)
            })
        .environment(\.postQueryEditing, PostQueryEditing(current: { query }, apply: { value in
            guard current?.sessionID == session.generation, session.state == .ready else { return }
            query = value; viewport.reset(); current?.search(value)
        }))
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("blacklist.temporary", systemImage: "eye.slash") { showBlacklist = true } } }
        .sheet(isPresented: $showBlacklist) { if let model { TemporaryBlacklistView(model: model) } }
        .task { configure() }
        .onChange(of: session.state) { configure() }
        .onChange(of: session.generation) { configure() }
        .onChange(of: session.savedExpressions) { configure() }
        .onChange(of: model?.query) { query = model?.query ?? "" }
        .onChange(of: session.preferences.blacklist) { model?.updateBlacklist(session.preferences.blacklist) }
    }
    private var postsSurface: some View {
        Group {
            if let model, model.sessionID == session.generation, session.state == .ready, let cache = session.mediaCache {
                if groups.isEmpty { ContentUnavailableView("follow.timelineEmpty", systemImage: "clock.arrow.circlepath", description: Text("follow.timelineHelp")) }
                else { PostCollectionContent(model: model, session: session, cache: cache, tileWidth: tileWidth, searchViewport: viewport) }
            } else { SessionReadinessView(session: session) }
        }
    }
    private func configure() {
        guard session.state == .ready, let api = session.api, let currentIdentity = session.identity else { return }
        let next = FollowLogic.timelineGroups(session.savedExpressions)
        let changed = identity != currentIdentity || groups != next || model == nil
        let value = TimelinePageLifecycle.configure(model: model, previousIdentity: identity, identity: currentIdentity,
            previousGroups: groups, records: session.savedExpressions, service: api, generation: session.generation,
            query: query, blacklist: session.preferences.blacklist, pageSize: session.preferences.pageSize)
        guard changed else { return }
        query = value.query; viewport.reset(); identity = currentIdentity; groups = next; model = value
    }
}

@MainActor enum TimelinePageLifecycle {
    static func configure(model: PostsModel?, previousIdentity: Identity?, identity: Identity, previousGroups: [[String]],
                          records: [SavedExpression], service: any PostServing, generation: UUID,
                          query: String, blacklist: String, pageSize: Int) -> PostsModel {
        let next = FollowLogic.timelineGroups(records)
        if previousIdentity == identity, let model {
            model.reconnect(service: service, sessionID: generation, blacklist: blacklist)
            if previousGroups != next {
                model.updateBlacklist(blacklist); model.setPageSize(pageSize)
                model.replaceSource(TimelinePosts(records: records, service: service), query: model.query)
            }
            return model
        }
        let expression = previousIdentity == identity ? (model?.query ?? query) : ""
        model?.cancel()
        let value = PostsModel(service: TimelinePosts(records: records, service: service), sessionID: generation,
                               query: expression, blacklist: blacklist, limit: pageSize)
        value.loadMore()
        return value
    }
}
