import SwiftUI

struct PostQueryEditing: Sendable {
    let current: @MainActor @Sendable () -> String
    let apply: @MainActor @Sendable (String) -> Void
}
private struct PostQueryEditingKey: EnvironmentKey { static let defaultValue: PostQueryEditing? = nil }
extension EnvironmentValues {
    var postQueryEditing: PostQueryEditing? {
        get { self[PostQueryEditingKey.self] }
        set { self[PostQueryEditingKey.self] = newValue }
    }
}

struct NativeTagLink: View {
    let tag: String
    let session: AccountSession
    var category: TagCategory?
    var mark: TagMark?
    @State private var showingInfo = false
    @Environment(\.postQueryEditing) private var queryEditing
    var body: some View {
        Group {
            if session.isBlocked(tag) || ["e621:", "help:", "howto:"].contains(where: tag.hasPrefix) {
                Button { showingInfo = true } label: { label }
            } else {
                NavigationLink(value: AppRoute.search(tag)) { label }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("route.tag", systemImage: "info.circle") { showingInfo = true }
            Button("action.copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = tag }
        }
        .sheet(isPresented: $showingInfo) {
            NativeRouteStack(session: session) {
                TagInfoView(tag: tag, session: session, close: { showingInfo = false })
                    .environment(\.postQueryEditing, queryEditing)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("action.done") { showingInfo = false } } }
            }
        }
    }
}

extension NativeTagLink {
    private var label: some View { TagChipLabel(tag: tag, category: category, mark: mark) }
}

struct TagInfoView: View {
    let tag: String
    let session: AccountSession
    var close: (() -> Void)?
    @State private var wiki: NativeWiki?
    @State private var owner: UUID?
    @State private var loading = true
    @State private var error: NativeAPIError?
    @State private var operationError: NativeAPIError?
    @State private var retry = UUID()
    @Environment(\.postQueryEditing) private var queryEditing
    private var rawTag: String { String(tag.drop(while: { $0 == "-" || $0 == "~" })) }
    private var saved: SavedExpression? { SavedExpression.lookup(tag, in: session.savedExpressions, text: \.expression) }
    private var following: Bool { saved?.kind == .update || saved?.kind == .notify }
    private var actionsAllowed: Bool { !["e621:", "help:", "howto:"].contains(where: tag.hasPrefix) }
    var body: some View {
        List {
            Section {
                NavigationLink(value: AppRoute.search(tag)) { Label("tag.search", systemImage: "magnifyingglass") }
                if let queryEditing, !tag.contains(where: \.isWhitespace) {
                    if SearchExpression(raw: queryEditing.current()).tokens.contains(tag) {
                        Button("tag.removeFromSearch", systemImage: "minus.magnifyingglass") { changeQuery(remove: true) }
                    } else {
                        Button("tag.addToSearch", systemImage: "plus.magnifyingglass") { changeQuery() }
                        Button("tag.subtractFromSearch", systemImage: "minus.magnifyingglass") { changeQuery(subtract: true) }
                    }
                }
            }
            if actionsAllowed {
                Section {
                    if !session.isBlocked(tag) {
                        Button(LocalizedStringKey(following ? "tag.unfollow" : "tag.follow"), systemImage: following ? "person.badge.minus" : "person.badge.plus") {
                            save(following ? nil : .update)
                        }
                        if following {
                            Toggle("tag.notify", isOn: Binding(get: { saved?.kind == .notify }, set: { save($0 ? .notify : .update) }))
                        }
                        Button(LocalizedStringKey(saved?.kind == .bookmark ? "tag.unbookmark" : "tag.bookmark"), systemImage: saved?.kind == .bookmark ? "bookmark.fill" : "bookmark") {
                            save(saved?.kind == .bookmark ? nil : .bookmark)
                        }
                    }
                    if saved == nil {
                        Button(LocalizedStringKey(session.isBlocked(tag) ? "tag.unblock" : "tag.block"), systemImage: session.isBlocked(tag) ? "checkmark.circle" : "hand.raised") {
                            let block = !session.isBlocked(tag)
                            Task {
                                do { try await session.setBlocked(tag, blocked: block) }
                                catch { operationError = error as? NativeAPIError ?? .storage }
                            }
                        }.disabled(session.isUpdatingBlacklist)
                    }
                    if let operationError { Text(operationError.message).foregroundStyle(.red) }
                    if operationError == .challenge { SessionChallengeButton(session: session) }
                }
            }
            Section("route.wiki") {
                if session.state != .ready { SessionReadinessView(session: session) }
                else if loading { ProgressView("community.loading") }
                else if let wiki, owner == session.generation {
                    NativeDTextContent(text: wiki.body, session: session)
                    NavigationLink(value: AppRoute.wiki(String(wiki.id))) { Label("wiki.details", systemImage: "info.circle") }
                } else if let error {
                    Text(error.message).foregroundStyle(.secondary)
                    if error == .challenge { SessionChallengeButton(session: session) }
                    Button("action.retry") { retry = UUID() }
                } else { Text("wiki.missing").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(rawTag.replacingOccurrences(of: "_", with: " ")).navigationBarTitleDisplayMode(.inline)
        .task(id: "\(session.generation)-\(session.state == .ready)-\(retry)") {
            wiki = nil; owner = nil
            guard session.state == .ready, let api = session.api else { loading = false; return }
            let generation = session.generation
            loading = true; error = nil; wiki = nil
            defer { if generation == session.generation { loading = false } }
            do {
                let values = try await api.wikis(page: 1, limit: session.preferences.pageSize, query: ["search[title]": rawTag])
                guard !Task.isCancelled, generation == session.generation else { return }
                wiki = values.first { $0.title == rawTag }; owner = generation
            } catch { if !Task.isCancelled, generation == session.generation { self.error = error as? NativeAPIError ?? .transport } }
        }
    }
    private func changeQuery(remove: Bool = false, subtract: Bool = false) {
        guard let queryEditing else { return }
        let original = SearchExpression(raw: queryEditing.current())
        let value = subtract ? "-" + tag : tag
        let next: String
        if remove { next = original.tokens.filter { $0 != tag }.joined(separator: " ") }
        else { next = original.tokens.contains(value) ? original.raw : original.appending(value).raw }
        close?(); queryEditing.apply(next)
    }
    private func save(_ kind: SavedExpression.Kind?) {
        do {
            try session.setSavedExpression(tag, kind: kind); operationError = nil
            session.identityStore.activity.changed()
            if kind == .notify { Task { await FollowNotifications.shared.requestPermission() } }
        }
        catch { operationError = .storage }
    }
}
