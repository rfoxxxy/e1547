import SwiftUI

struct CommentsView: View {
    let postID: Int64
    let session: AccountSession
    @State private var model: CommunityListModel<NativeComment>?
    @State private var avatars: CommunityAvatars?
    @State private var owner: UUID?
    @State private var oldest = true
    @State private var bodyFilter = ""
    @State private var creator = ""
    @State private var postTags = ""
    @State private var filters = false
    @State private var draft: CommunityDraft?
    private var canWrite: Bool { session.state == .ready && session.identity?.username != nil }
    var body: some View {
        Group {
            if let model, owner == session.generation, session.state == .ready {
                List {
                    ForEach(model.visible) { comment in row(comment, model: model) }
                    CommunityListStatus(model: model)
                }
                .refreshable { await model.refresh() }
                .onChange(of: model.error) { if model.error == .challenge { session.requireChallenge() } }
            } else { SessionReadinessView(session: session) }
        }
        .navigationTitle(Text("comments.title \(postID)")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if canWrite { Button("comments.write", systemImage: "square.and.pencil") { draft = CommunityDraft(body: "", owner: session.identity) } }
                Menu {
                    Toggle("community.oldest", isOn: $oldest)
                    Button("search.filters", systemImage: "line.3.horizontal.decrease") { filters = true }
                } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("comments.options") }
            }
        }
        .sheet(isPresented: $filters) { filterForm }
        .sheet(item: $draft) { draft in
            CommunityComposer(title: draft.editingID == nil ? "comments.write" : "comments.edit", body: draft.body, session: session, canSubmit: model != nil && owner == session.generation) { text in
                try await send(text, draft: draft)
            }
        }
        .task { configure() }
        .onDisappear { model?.pauseLoading() }
        .onChange(of: oldest) { configure(force: true) }
        .onChange(of: session.state) { configure() }
        .onChange(of: session.generation) {
            model?.cancel(); model = nil; avatars?.cancel(); avatars = nil
            if draft?.belongs(to: session.identity) != true { draft = nil }
            configure()
        }
        .onChange(of: session.preferences.blacklist) { if model?.visible.isEmpty == true { model?.loadMore() } }
    }
    private func row(_ comment: NativeComment, model: CommunityListModel<NativeComment>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CommunityHeader(author: comment.creatorName, authorID: comment.creatorID, created: comment.createdAt, updated: comment.updatedAt, hidden: comment.hidden,
                            avatar: avatars?.state(for: comment.creatorID, blacklist: session.preferences.blacklist) ?? .loading, cache: session.mediaCache)
            NativeDTextContent(text: comment.body, session: session)
            CommunityWarning(warning: comment.warning)
            HStack {
                Button { vote(comment, score: 1) } label: {
                    Image(systemName: comment.vote == 1 ? "arrow.up.circle.fill" : "arrow.up.circle")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("post.vote.up").disabled(!canWrite)
                Text(comment.score.formatted()).monospacedDigit()
                Button { vote(comment, score: -1) } label: {
                    Image(systemName: comment.vote == -1 ? "arrow.down.circle.fill" : "arrow.down.circle")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("post.vote.down").disabled(!canWrite)
                Spacer()
                Menu {
                    if canWrite {
                        Button("community.quote", systemImage: "quote.bubble") {
                            draft = CommunityDraft(body: CommunityQuote.make(body: comment.body, author: comment.creatorName, authorID: comment.creatorID), owner: session.identity)
                        }
                        if comment.creatorID == session.profile?.id {
                            Button("action.edit", systemImage: "pencil") { draft = CommunityDraft(body: comment.body, editingID: comment.id, owner: session.identity) }
                        }
                        NavigationLink(value: AppRoute.report(ReportTarget(kind: .comment, id: comment.id))) { Label("route.report", systemImage: "exclamationmark.bubble") }
                    }
                    Button("community.copyID", systemImage: "number") { UIPasteboard.general.string = String(comment.id) }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("community.actions")
            }.buttonStyle(.borderless).disabled(model.busy.contains(comment.id))
        }.padding(.vertical, 8)
    }
    private func configure(force: Bool = false) {
        guard session.state == .ready, let api = session.api, force || owner != session.generation else { return }
        model?.cancel(); owner = session.generation
        var query = ["group_by": "comment", "search[post_id]": String(postID), "search[order]": oldest ? "id_asc" : "id_desc"]
        for (key, value) in ["search[body_matches]": bodyFilter, "search[creator_name]": creator, "search[post_tags_match]": postTags] where !value.isEmpty { query[key] = value }
        let limit = session.preferences.pageSize
        let created = CommunityListModel<NativeComment>(fetch: { page in try await api.comments(page: page, limit: limit, query: query) },
            permits: { !session.isBlocked("user:\($0.creatorID)") })
        // Authors stay cached across filters and refreshes of this session.
        let book: CommunityAvatars
        if let avatars, avatars.owner == session.generation { book = avatars }
        else { avatars?.cancel(); book = CommunityAvatars(service: api, owner: session.generation); avatars = book }
        created.pageLoaded = { [weak book] page in book?.load(page.map(\.creatorID)) }
        model = created; created.loadMore()
    }
    private func vote(_ comment: NativeComment, score: Int) {
        guard canWrite, let api = session.api, let model else { return }
        var optimistic = comment
        let target = comment.vote == score ? 0 : score
        optimistic.score += target - (comment.vote ?? 0); optimistic.vote = target
        Task {
            try? await model.mutate(id: comment.id, optimistic: optimistic) {
                let result = try await api.voteComment(id: comment.id, score: score, noUnvote: false)
                var accepted = optimistic; accepted.score = result.score; accepted.vote = result.ours
                return accepted
            }
        }
    }
    private func send(_ body: String, draft: CommunityDraft) async throws {
        guard canWrite, draft.belongs(to: session.identity), let api = session.api, let model,
              let currentUserID = session.profile?.id else { throw NativeAPIError.authentication }
        try await CommunitySubmission.comment(body: body, editingID: draft.editingID, postID: postID, currentUserID: currentUserID, api: api, model: model)
    }
    private var filterForm: some View {
        NavigationStack {
            Form {
                TextField("community.searchBody", text: $bodyFilter)
                TextField("community.creator", text: $creator).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("comments.postTags", text: $postTags).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            .navigationTitle("search.filters")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("action.cancel") { filters = false } } }
            .flowFooter { FlowActionButton(title: "route.search") { filters = false; configure(force: true) } }
        }
    }
}
