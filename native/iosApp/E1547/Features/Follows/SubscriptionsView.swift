import SwiftUI

extension SavedExpression.Kind: CaseIterable {
    static var allCases: [Self] { [.update, .notify, .bookmark] }
    var title: LocalizedStringKey { LocalizedStringKey("follow.kind." + rawValue) }
}
extension SavedExpression {
    var destination: AppRoute {
        if let poolID { return (unseenCount ?? 0) > 0 ? .poolLatest(poolID) : .pool(poolID) }
        return .search(expression)
    }
}

struct SubscriptionsView: View {
    let session: AccountSession
    var bookmarks = false
    @State private var query = ""
    @State private var titleFilter = ""
    @NativePreferenceStorage("follows.unseenOnly") private var unseenOnly = false
    @State private var rows: [SavedExpression] = []
    @State private var selection: Set<UUID> = []
    @State private var editMode = EditMode.inactive
    @State private var error: NativeAPIError?
    @State private var editing: SavedExpression?
    @State private var adding = false
    @State private var multiline = false
    @State private var filters = false
    private var activity: NativeActivity { session.identityStore.activity }
    private var matching: [SavedExpression] {
        rows.filter {
            (bookmarks ? $0.kind == .bookmark : $0.kind != .bookmark) &&
            (query.isEmpty || $0.expression.localizedStandardContains(query)) &&
            (titleFilter.isEmpty || $0.displayName.localizedStandardContains(titleFilter))
        }
    }
    private var visible: [SavedExpression] {
        let unseen = matching.filter { ($0.unseenCount ?? 0) > 0 }
        return !bookmarks && unseenOnly && !unseen.isEmpty ? unseen : matching
    }
    private var visibleIDs: Set<UUID> { Set(visible.map(\.id)) }
    private var allVisibleSelected: Bool { !visibleIDs.isEmpty && visibleIDs.isSubset(of: selection) }
    private var listSurface: some View {
        List(selection: $selection) {
            if !bookmarks {
                NativeCollectionLink(route: AppRoute.timeline) { Label("route.timeline", systemImage: "clock.arrow.circlepath") }
                    .disabled(editMode == .active)
            }
            ForEach(visible) { value in
                Group {
                    if editMode == .active { row(value) }
                    else { NativeCollectionLink(route: value.destination) { row(value) } }
                }.tag(value.id)
                    .contextMenu { actions(value) }
                    .swipeActions {
                        Button("action.delete", role: .destructive) { mutate { try activity.follows.remove(ids: [value.id], identityID: value.identityID) } }
                        Button("follow.markRead") { markRead([value.id]) }.tint(.accentColor)
                    }
            }
            if visible.isEmpty { ContentUnavailableView(LocalizedStringKey(bookmarks ? "follow.emptyBookmarks" : "follow.empty"), systemImage: bookmarks ? "bookmark" : "bell") }
            if let identity = session.identity, let progress = activity.progress[identity.id] {
                Section {
                    ProgressView(value: Double(progress.completed), total: Double(max(1, progress.total)))
                    HStack { Text("follow.progress \(progress.completed) \(progress.total)"); Spacer(); Button("action.cancel") { activity.cancel(identity.id) } }
                }
            }
            if let failure = error ?? session.identity.flatMap({ activity.errors[$0.id] }) {
                Text(failure.message).foregroundStyle(.secondary)
                if failure == .challenge { SessionChallengeButton(session: session) }
            }
            if let identity = session.identity, (try? session.identityStore.requiresNotificationConsent(for: identity.id)) == true {
                Section {
                    Text("backup.notificationsConsent")
                    Button("follow.enableNotifications") { Task { await FollowNotifications.shared.requestPermission(store: session.identityStore, identityID: identity.id) } }
                }
            }
            if FollowNotifications.shared.denied { Text("follow.notificationsDenied").foregroundStyle(.secondary) }
        }
    }
    var body: some View {
        listSurface
        .navigationTitle(LocalizedStringKey(bookmarks ? "route.bookmarks" : "route.subscriptions"))
        .nativeContextSearch(text: $query, session: session, prompt: "follow.search", live: true)
        .refreshable { if let identity = session.identity { _ = await activity.sync(identity, force: true, notifications: false); reload() } }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("follow.add", systemImage: "plus") { adding = true } }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("search.filters", systemImage: "line.3.horizontal.decrease") { filters = true }
                    if !bookmarks { Toggle("follow.unseenOnly", isOn: $unseenOnly) }
                    Button("follow.markAllRead", systemImage: "envelope.open") { markRead(Set(matching.map(\.id))) }
                    Button("follow.forceSync", systemImage: "arrow.clockwise") { if let identity = session.identity { activity.start(identity, force: true) } }
                    Button("follow.editAll", systemImage: "text.alignleft") { multiline = true }
                    Button(LocalizedStringKey(allVisibleSelected ? "posts.selection.none" : "posts.selection.all")) {
                        editMode = .active
                        selection = allVisibleSelected ? [] : visibleIDs
                    }.disabled(visible.isEmpty)
                    EditButton()
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("follow.options")
                .accessibilityIdentifier("follow.options")
            }
        }
        .localSelectionBar(visible: !selection.isEmpty) {
            if !selection.isEmpty {
                HStack {
                    Menu("follow.bulk") {
                        Button("follow.markRead") { if markRead(selection.intersection(visibleIDs)) { selection = [] } }
                        ForEach(SavedExpression.Kind.allCases, id: \.rawValue) { kind in
                            Button(kind.title) { if setKind(kind, ids: selection.intersection(visibleIDs)) { selection = [] } }
                        }
                        Button("action.delete", role: .destructive) {
                            guard let identity = session.identity else { return }
                            let ids = selection.intersection(visibleIDs)
                            if mutate({ try activity.follows.remove(ids: ids, identityID: identity.id) }) { selection = [] }
                        }
                    }.controlSize(.large).buttonStyle(.borderedProminent)
                    Spacer(); Text("follow.selected \(selection.count)").foregroundStyle(.secondary)
                }
            }
        }
        .environment(\.editMode, $editMode)
        .onChange(of: editMode) { if editMode != .active { selection = [] } }
        .onChange(of: visible.map(\.id)) { selection.formIntersection(visibleIDs) }
        .sheet(item: $editing) { FollowEditorView(session: session, value: $0, initialKind: bookmarks ? .bookmark : .update) }
        .sheet(isPresented: $adding) { FollowEditorView(session: session, initialKind: bookmarks ? .bookmark : .update) }
        .sheet(isPresented: $multiline) { FollowMultilineEditor(session: session) }
        .sheet(isPresented: $filters) {
            NavigationStack {
                Form { TextField("follow.titleFilter", text: $titleFilter); if !bookmarks { Toggle("follow.unseenOnly", isOn: $unseenOnly) } }
                    .navigationTitle("search.filters")
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("action.done") { filters = false } } }
            }
        }
        .task { reload(); if let identity = session.identity { activity.start(identity) }; _ = await FollowNotifications.shared.authorized() }
        .onChange(of: activity.revision) { reload(); session.reloadLocalState() }
        .onChange(of: session.savedExpressions) { reload() }
        .onChange(of: session.identity) { selection = []; editing = nil; adding = false; multiline = false; reload(); if let identity = session.identity { activity.start(identity) } }
    }
    private var searchRevision: SearchRevision {
        SearchRevision(rows: visible, progress: session.identity.flatMap { activity.progress[$0.id] },
                       error: error ?? session.identity.flatMap { activity.errors[$0.id] }, denied: FollowNotifications.shared.denied)
    }
    private struct SearchRevision: Equatable {
        let rows: [SavedExpression]
        let progress: FollowProgress?
        let error: NativeAPIError?
        let denied: Bool
    }
    private func row(_ value: SavedExpression) -> some View {
        HStack(spacing: 12) {
            LocalRecordThumbnail(postID: value.thumbnailPostID ?? value.latestPostID, session: session).frame(width: 64, height: 72).clipShape(.rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 4) {
                Text(value.displayName).font(.headline).lineLimit(2)
                if let alias = value.alias { Text("follow.alias \(alias)").font(.caption).foregroundStyle(.secondary) }
                if value.title != nil { Text(value.expression).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                if let count = value.unseenCount, count > 0 {
                    Group {
                        if count >= 5 { AppQuantityText(.unseenPostsAtLeast, count: count) }
                        else { AppQuantityText(.unseenPosts, count: count) }
                    }.font(.subheadline).foregroundStyle(.tint)
                }
            }
            Spacer(minLength: 0)
            if value.kind == .notify { Image(systemName: "bell.fill").foregroundStyle(.secondary).accessibilityLabel("follow.kind.notify") }
        }
    }
    @ViewBuilder private func actions(_ value: SavedExpression) -> some View {
        Button("follow.markRead", systemImage: "envelope.open") { markRead([value.id]) }
        Button("action.edit", systemImage: "pencil") { editing = value }
        ForEach(SavedExpression.Kind.allCases.filter { $0 != value.kind }, id: \.rawValue) { kind in Button(kind.title) { setKind(kind, ids: [value.id]) } }
        Button("action.copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = value.expression }
        Button("action.delete", role: .destructive) { mutate { try activity.follows.remove(ids: [value.id], identityID: value.identityID) } }
    }
    private func reload() {
        guard let identity = session.identity else { rows = []; selection = []; return }
        do { rows = try activity.follows.all(for: identity.id); selection.formIntersection(visibleIDs) }
        catch { self.error = .storage }
    }
    @discardableResult private func mutate(_ work: () throws -> Void) -> Bool {
        do { try work(); error = nil; activity.changed(); session.reloadLocalState(); reload(); return true }
        catch { self.error = error as? NativeAPIError ?? .storage; return false }
    }
    @discardableResult private func markRead(_ ids: Set<UUID>) -> Bool {
        guard let identity = session.identity else { return false }
        return mutate { try activity.follows.markRead(ids: ids, identityID: identity.id); FollowNotifications.shared.remove(identityID: identity.id, followIDs: Array(ids)) }
    }
    @discardableResult private func setKind(_ kind: SavedExpression.Kind, ids: Set<UUID>) -> Bool {
        guard let identity = session.identity else { return false }
        guard mutate({ try activity.follows.setKind(kind, ids: ids, identityID: identity.id) }) else { return false }
        if kind == .notify { Task { await FollowNotifications.shared.requestPermission(store: session.identityStore, identityID: identity.id) } }
        return true
    }
}

extension View {
    @ViewBuilder func localSelectionBar<Bar: View>(visible: Bool, @ViewBuilder content: () -> Bar) -> some View {
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: .bottom, spacing: 0) { if visible { content().padding() } }
                .scrollEdgeEffectStyle(.soft, for: .bottom)
        } else {
            safeAreaInset(edge: .bottom, spacing: 0) { if visible { content().padding().frame(maxWidth: .infinity).background(.bar) } }
        }
    }
}

struct LocalRecordThumbnail: View {
    let postID: Int64?
    let session: AccountSession
    @State private var post: Post?
    @State private var generation: UUID?
    private var blocked: Bool { post.map { !BlacklistMatcher.deniers(for: $0, rules: session.preferences.blacklist.components(separatedBy: .newlines)).isEmpty } ?? true }
    var body: some View {
        Rectangle().fill(.secondary.opacity(0.08)).overlay {
            if generation == session.generation, session.state == .ready, let post, !blocked, !post.isDeleted,
               let source = post.sampleURL ?? post.previewURL, let cache = session.mediaCache {
                cache.image(source).resizable().cancelOnDisappear(true).scaledToFill()
            } else { Image(systemName: post == nil ? "photo" : blocked ? "eye.slash" : "trash").foregroundStyle(.secondary) }
        }.clipped().accessibilityHidden(true)
        .task(id: "\(session.generation)-\(postID ?? 0)-\(session.state == .ready)") {
            post = nil; generation = nil
            guard let postID, session.state == .ready, let api = session.api else { return }
            let owner = session.generation
            let result = try? await api.post(id: postID)
            guard !Task.isCancelled, session.generation == owner else { return }
            post = result; generation = owner
        }
    }
}
