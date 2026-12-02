import SwiftUI

struct TopicView: View {
    let id: Int64
    let session: AccountSession
    @State private var topic: NativeTopic?
    @State private var model: CommunityListModel<NativeReply>?
    @State private var avatars: CommunityAvatars?
    @State private var owner: UUID?
    @State private var error: NativeAPIError?
    @State private var oldest = true
    @State private var bodyFilter = ""
    @State private var creator = ""
    @State private var filters = false
    @State private var info = false
    @State private var draft: CommunityDraft?
    @State private var retry = UUID()
    private var blockedByLock: Bool { topic?.locked == true && (session.profile?.level ?? 0) < 70 }
    private var canCreateReply: Bool { session.state == .ready && session.identity?.username != nil && topic != nil && !blockedByLock }
    var body: some View {
        Group {
            if session.state != .ready { SessionReadinessView(session: session) }
            else if let model, owner == session.generation {
                List {
                    if blockedByLock { Label("forum.locked.help", systemImage: "lock").foregroundStyle(.secondary) }
                    ForEach(model.visible) { reply in row(reply, model: model) }
                    CommunityListStatus(model: model)
                }.refreshable { await model.refresh(); await refreshTopic() }
                    .onChange(of: model.error) { if model.error == .challenge { session.requireChallenge() } }
                    .onChange(of: model.loading) {
                        guard !model.loading, model.error == nil, owner == session.generation, let topic, let identity = session.identity else { return }
                        session.identityStore.activity.record(HistoryRequest(link: "/forum_topics/\(id)", category: .items, type: .topics, title: topic.title, subtitle: model.visible.first?.body), identityID: identity.id)
                    }
            } else if let error {
                ContentUnavailableView { Label("forum.failed", systemImage: "exclamationmark.triangle") }
                    description: { Text(error.message) } actions: { Button("action.retry") { retry = UUID() } }
            } else { ProgressView("community.loading") }
        }
        .navigationTitle(topic?.title ?? String(localized: "route.forum")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if canCreateReply { Button("replies.write", systemImage: "square.and.pencil") { draft = CommunityDraft(body: "", owner: session.identity) } }
                Menu {
                    Button("forum.info", systemImage: "info.circle") { info = true }.disabled(topic == nil)
                    Toggle("community.oldest", isOn: $oldest)
                    Button("search.filters", systemImage: "slider.horizontal.3") { filters = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("forum.options")
                .accessibilityIdentifier("topic.options")
            }
        }
        .sheet(isPresented: $info) { if let topic { TopicInfoView(topic: topic, session: session) } }
        .sheet(isPresented: $filters) { filterForm }
        .sheet(item: $draft) { draft in
            CommunityComposer(title: draft.editingID == nil ? "replies.write" : "replies.edit", body: draft.body, session: session, canSubmit: model != nil && topic != nil && owner == session.generation) { try await send($0, draft: draft) }
        }
        .task(id: "\(session.generation)-\(session.state == .ready)-\(retry)") { await load() }
        .onDisappear { model?.pauseLoading() }
        .onChange(of: oldest) { configureReplies() }
        .onChange(of: session.preferences.blacklist) { if model?.visible.isEmpty == true { model?.loadMore() } }
        .onChange(of: session.generation) {
            model?.cancel(); model = nil; topic = nil; avatars?.cancel(); avatars = nil
            if draft?.belongs(to: session.identity) != true { draft = nil }
        }
    }
    private func row(_ reply: NativeReply, model: CommunityListModel<NativeReply>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CommunityHeader(author: reply.creatorName, authorID: reply.creatorID, created: reply.createdAt, updated: reply.updatedAt, hidden: reply.hidden,
                            avatar: avatars?.state(for: reply.creatorID, blacklist: session.preferences.blacklist) ?? .loading, cache: session.mediaCache)
            NativeDTextContent(text: reply.body, session: session)
            CommunityWarning(warning: reply.warning)
            HStack {
                Spacer()
                Menu {
                    if canCreateReply {
                        Button("community.quote", systemImage: "quote.bubble") { draft = CommunityDraft(body: CommunityQuote.make(body: reply.body, author: reply.creatorName, authorID: reply.creatorID), owner: session.identity) }
                    }
                    if canEditOwned(reply) { Button("action.edit", systemImage: "pencil") { draft = CommunityDraft(body: reply.body, editingID: reply.id, owner: session.identity) } }
                    if session.identity?.username != nil {
                        NavigationLink(value: AppRoute.report(ReportTarget(kind: .reply, id: reply.id))) { Label("route.report", systemImage: "exclamationmark.bubble") }
                    }
                    Button("community.copyID", systemImage: "number") { UIPasteboard.general.string = String(reply.id) }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("community.actions").disabled(model.busy.contains(reply.id))
            }
        }.padding(.vertical, 8)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("topic.reply.\(reply.id)")
    }
    private func load() async {
        // Navigation back restarts the task but must keep the existing pages.
        guard !Task.isCancelled, session.state == .ready,
              owner != session.generation || model == nil || topic == nil else { return }
        let generation = session.generation
        owner = generation; error = nil
        await refreshTopic()
        guard !Task.isCancelled, generation == session.generation, owner == generation,
              topic != nil, model == nil else { return }
        configureReplies()
    }
    private func refreshTopic() async {
        guard let api = session.api else { return }
        let generation = session.generation
        do {
            let value = try await api.topic(id: id)
            guard !Task.isCancelled, generation == session.generation else { return }
            topic = value
        } catch { if !Task.isCancelled, generation == session.generation { self.error = error as? NativeAPIError ?? .transport } }
    }
    private func configureReplies() {
        guard session.state == .ready, let api = session.api, owner == session.generation else { return }
        model?.cancel()
        let query = ["search[topic_id]": String(id), "search[order]": oldest ? "id_asc" : "id_desc",
                     "search[body_matches]": bodyFilter, "search[creator_name]": creator].filter { !$0.value.isEmpty }
        let limit = session.preferences.pageSize
        let created = CommunityListModel<NativeReply>(fetch: { try await api.replies(page: $0, limit: limit, query: query) },
                                                     permits: { !session.isBlocked("user:\($0.creatorID)") })
        // Authors stay cached across filters and refreshes of this session.
        let book: CommunityAvatars
        if let avatars, avatars.owner == session.generation { book = avatars }
        else { avatars?.cancel(); book = CommunityAvatars(service: api, owner: session.generation); avatars = book }
        created.pageLoaded = { [weak book] page in book?.load(page.map(\.creatorID)) }
        model = created; created.loadMore()
    }
    private func canEditOwned(_ reply: NativeReply) -> Bool {
        session.state == .ready && session.identity?.username != nil && reply.creatorID == session.profile?.id && topic != nil && !blockedByLock
    }
    private func send(_ body: String, draft: CommunityDraft) async throws {
        guard session.state == .ready, session.identity?.username != nil, draft.belongs(to: session.identity),
              let api = session.api, let model, topic != nil, let currentUserID = session.profile?.id else { throw NativeAPIError.authentication }
        try await CommunitySubmission.reply(body: body, editingID: draft.editingID, topicID: id, currentUserID: currentUserID,
                                             locked: blockedByLock, api: api, model: model)
        if draft.editingID == nil { await refreshTopic() }
    }
    private var filterForm: some View {
        NavigationStack {
            Form {
                TextField("community.searchBody", text: $bodyFilter)
                TextField("community.creator", text: $creator).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            .navigationTitle("search.filters")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("action.cancel") { filters = false } } }
            .flowFooter { FlowActionButton(title: "route.search") { filters = false; configureReplies() } }
        }
    }
}

private struct TopicInfoView: View {
    let topic: NativeTopic
    let session: AccountSession
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NativeRouteStack(session: session) {
            List {
                LabeledContent("community.id", value: String(topic.id)).contextMenu { Button("community.copyID") { UIPasteboard.general.string = String(topic.id) } }
                AppQuantityText(.forumReplies, count: topic.responseCount)
                LabeledContent("forum.locked", value: String(localized: topic.locked ? "filter.yes" : "filter.no"))
                LabeledContent("post.uploaded", value: NativeTimestamp.display(topic.createdAt))
                if let updated = topic.updatedAt { LabeledContent("post.updated", value: NativeTimestamp.display(updated)) }
                if let base = session.identity.flatMap({ URL(string: $0.host) }) { ShareLink(item: base.appending(path: "forum_topics/\(topic.id)")) { Label("action.share", systemImage: "square.and.arrow.up") } }
            }
            .navigationTitle(topic.title)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("action.done") { dismiss() } } }
        }
    }
}

struct ReplyDestinationView: View {
    let id: Int64
    let session: AccountSession
    @State private var reply: NativeReply?
    @State private var error: NativeAPIError?
    @State private var owner: UUID?
    @State private var retry = UUID()
    var body: some View {
        Group {
            if let reply, owner == session.generation { TopicView(id: reply.topicID, session: session) }
            else if session.state != .ready { SessionReadinessView(session: session) }
            else if let error { ContentUnavailableView { Label("replies.failed", systemImage: "exclamationmark.triangle") } description: { Text(error.message) } actions: { Button("action.retry") { retry = UUID() } } }
            else { ProgressView("community.loading") }
        }
        .task(id: "\(session.generation)-\(session.state == .ready)-\(retry)") {
            guard session.state == .ready, let api = session.api else { return }
            let generation = session.generation; error = nil
            do {
                let value = try await api.reply(id: id)
                guard !Task.isCancelled, generation == session.generation else { return }
                reply = value; owner = generation
            } catch { if !Task.isCancelled, generation == session.generation { self.error = error as? NativeAPIError ?? .transport } }
        }
    }
}
