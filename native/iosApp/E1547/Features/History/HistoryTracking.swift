import SwiftUI

extension HistoryRequest {
    static func post(_ post: Post, blacklist: String) -> Self {
        Self(link: "/posts/\(post.id)", category: .items, type: .posts, subtitle: post.description.nilIfEmpty).withThumbnails([post], blacklist: blacklist)
    }
    static func posts(query: String, posts: [Post], blacklist: String) -> Self {
        Self(link: relativeLink(path: "/posts", query: query.isEmpty ? [:] : ["tags": query]), category: .searches, type: .posts).withThumbnails(posts, blacklist: blacklist)
    }
    static func pool(_ pool: NativePool, posts: [Post], blacklist: String) -> Self {
        Self(link: "/pools/\(pool.id)", category: .items, type: .pools, title: pool.name, subtitle: pool.description.nilIfEmpty).withThumbnails(posts, blacklist: blacklist)
    }
    static func subtitle(_ values: [(String, String)]) -> String? {
        values.prefix(5).map { "* \"" + $0.1.replacingOccurrences(of: "\"", with: "'") + "\":" + $0.0 }.joined(separator: "\n").nilIfEmpty
    }
}

private struct PostVisitTracking: ViewModifier {
    let model: PostsModel
    let session: AccountSession
    let pool: NativePool?
    func body(content: Content) -> some View {
        content.onAppear(perform: record).onChange(of: model.isLoading) { if !model.isLoading { record() } }
    }
    private func record() {
        guard session.state == .ready, model.sessionID == session.generation, !model.isLoading, model.error == nil,
              model.nextPage > 1, let identity = session.identity else { return }
        let activity = session.identityStore.activity
        let request: HistoryRequest
        if let pool {
            request = .pool(pool, posts: model.posts, blacklist: session.preferences.blacklist)
            activity.visited(expression: "pool:\(pool.id)", posts: model.posts, pool: pool, identityID: identity.id)
        } else {
            request = .posts(query: model.query, posts: model.posts, blacklist: session.preferences.blacklist)
            activity.visited(expression: model.query, posts: model.posts, identityID: identity.id)
        }
        activity.record(request, identityID: identity.id)
    }
}
extension View {
    func postVisitTracking(model: PostsModel, session: AccountSession, pool: NativePool? = nil) -> some View { modifier(PostVisitTracking(model: model, session: session, pool: pool)) }
    func postItemVisitTracking(model: PostsModel, session: AccountSession) -> some View { modifier(PostItemVisitTracking(model: model, session: session)) }
}

private struct PostItemVisitTracking: ViewModifier {
    let model: PostsModel
    let session: AccountSession
    func body(content: Content) -> some View {
        content.onAppear(perform: record).onChange(of: model.selectedID) { record() }.onChange(of: session.state) { record() }
    }
    private func record() {
        guard session.state == .ready, model.sessionID == session.generation, let identity = session.identity,
              let post = model.posts.first(where: { $0.id == model.selectedID }) else { return }
        session.identityStore.activity.record(.post(post, blacklist: session.preferences.blacklist), identityID: identity.id)
    }
}
