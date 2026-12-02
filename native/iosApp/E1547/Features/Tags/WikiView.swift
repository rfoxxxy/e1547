import SwiftUI

struct WikiView: View {
    let lookup: String
    let session: AccountSession
    @State private var wiki: NativeWiki?
    @State private var error: NativeAPIError?
    @State private var owner: UUID?
    @State private var retry = UUID()
    var body: some View {
        Group {
            if session.state != .ready { SessionReadinessView(session: session) }
            else if let wiki, owner == session.generation {
                List {
                    NativeDTextContent(text: wiki.body, session: session)
                    Section("wiki.details") {
                        LabeledContent("community.id", value: String(wiki.id)).contextMenu { Button("community.copyID") { UIPasteboard.general.string = String(wiki.id) } }
                        if !wiki.otherNames.isEmpty { LabeledContent("wiki.aliases", value: wiki.otherNames.joined(separator: ", ")) }
                        LabeledContent("post.uploaded", value: NativeTimestamp.display(wiki.createdAt))
                        if let updated = wiki.updatedAt { LabeledContent("post.updated", value: NativeTimestamp.display(updated)) }
                        LabeledContent("forum.locked", value: String(localized: wiki.locked ? "filter.yes" : "filter.no"))
                    }
                }
            } else if let error {
                ContentUnavailableView {
                    Label(error == .http(status: 404) ? "wiki.missing" : "wiki.failed", systemImage: "book.closed")
                } description: { Text(error.message) } actions: { if error != .http(status: 404) { Button("action.retry") { retry = UUID() } } }
            } else { ProgressView("community.loading") }
        }
        .navigationTitle(wiki?.title.replacingOccurrences(of: "_", with: " ") ?? String(localized: "route.wiki"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let wiki {
                    NavigationLink(value: AppRoute.search(wiki.title)) { Image(systemName: "magnifyingglass").accessibilityLabel("tag.search") }
                    if let base = session.identity.flatMap({ URL(string: $0.host) }) {
                        ShareLink(item: base.appending(path: "wiki_pages/\(wiki.id)")) { Image(systemName: "square.and.arrow.up").accessibilityLabel("action.share") }
                    }
                }
            }
        }
        .task(id: "\(session.generation)-\(session.state == .ready)-\(retry)") {
            guard session.state == .ready, let api = session.api else { return }
            let generation = session.generation; error = nil
            do {
                let value = try await api.wiki(lookup: lookup)
                guard !Task.isCancelled, generation == session.generation else { return }
                wiki = value; owner = generation
                if let identity = session.identity {
                    session.identityStore.activity.record(HistoryRequest(link: HistoryRequest.relativeLink(path: "/wiki_pages/" + value.title), category: .items, type: .wikis, subtitle: value.body.nilIfEmpty), identityID: identity.id)
                }
            } catch {
                guard !Task.isCancelled, generation == session.generation else { return }
                self.error = error as? NativeAPIError ?? .transport
                if self.error == .challenge { session.requireChallenge() }
            }
        }
    }
}
