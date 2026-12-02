import SwiftUI

/// Each presented flow has one typed path. Reader links and NavigationLink
/// values use this same stack instead of mixing item and path destinations.
struct NativeRouteStack<Content: View>: View {
    let session: AccountSession
    private let content: Content
    @State private var path: [AppRoute] = []
    @State private var postEditor: PostEditorRequest?
    init(session: AccountSession, @ViewBuilder content: () -> Content) {
        self.session = session; self.content = content()
    }
    var body: some View {
        NavigationStack(path: $path) {
            content.contentDestinations(session: session)
        }
        .environment(\.nativeContentNavigation, NativeContentNavigation(
            open: { path.append($0) },
            editPost: { post in
                if let identity = session.identity { postEditor = PostEditorRequest(post: post, identity: identity) }
            }
        ))
        .sheet(item: $postEditor) { request in PostEditorView(post: request.post, session: session).id(request.id) }
        .onChange(of: session.identity) {
            path = []
            if postEditor?.identity != session.identity { postEditor = nil }
        }
    }
}
extension View {
    func contentDestinations(session: AccountSession) -> some View {
        navigationDestination(for: AppRoute.self) { RouteView(route: $0, store: session.identityStore, session: session) }
    }
}
