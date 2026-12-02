import SwiftUI

struct LibraryView: View {
    let session: AccountSession
    @State private var query = ""
    private var entries: [(route: AppRoute, title: String)] {
        [(.pools, String(localized: "route.pools")), (.bookmarks, String(localized: "route.bookmarks")),
         (.forum, String(localized: "route.forum")), (.history, String(localized: "route.history")),
         (.tasks, String(localized: "route.tasks"))]
    }
    private var listSurface: some View {
        List {
            ForEach(entries.filter { query.isEmpty || $0.title.localizedStandardContains(query) }, id: \.route) { entry in
                NativeCollectionLink(route: entry.route) { Label(entry.title, systemImage: entry.route.symbol) }
            }
        }
    }
    var body: some View {
        listSurface.nativeContextSearch(text: $query, session: session, prompt: "library.search", live: true)
    }
}
