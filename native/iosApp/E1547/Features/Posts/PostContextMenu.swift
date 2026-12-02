import SwiftUI

/// The caller owns navigation and export presentation outside the ephemeral menu.
struct PostContextMenu: View {
    let post: Post
    let session: AccountSession
    let blocked: Bool
    var exportDisabled = false
    var isSelected = false
    var select: (() -> Void)?
    let open: () -> Void
    let export: () -> Void
    @Environment(\.nativeContentNavigation) private var navigation
    @AppStorage("posts.upvoteFavorites") private var upvoteFavorites = false
    var body: some View {
        Button("post.open", systemImage: "arrow.up.forward.app", action: open)
        if let select {
            Button(LocalizedStringKey(isSelected ? "posts.selection.deselect" : "posts.selection.select"),
                   systemImage: isSelected ? "checkmark.circle.fill" : "checkmark.circle", action: select)
        }
        if let base = session.identity.flatMap({ URL(string: $0.host) }) {
            let url = base.appending(path: "posts/\(post.id)")
            ShareLink(item: url) { Label("action.share", systemImage: "square.and.arrow.up") }
            Button("post.copyLink", systemImage: "link") { UIPasteboard.general.url = url }
        }
        Button("media.download.original", systemImage: "square.and.arrow.down", action: export)
            .disabled(exportDisabled || blocked || post.isDeleted || post.fileURL == nil)
        if session.identity?.username != nil, session.state == .ready, let api = session.api {
            Divider()
            Button(LocalizedStringKey(post.favorited ? "post.favorite.remove" : "post.favorite.add"), systemImage: post.favorited ? "heart.slash" : "heart") {
                Task { _ = await api.postMutations.favorite(id: post.id, api: api, upvote: upvoteFavorites) }
            }.disabled(api.postMutations.busy.contains(post.id))
            Button(LocalizedStringKey(post.vote == 1 ? "post.vote.retractUp" : "post.vote.up"), systemImage: "arrow.up") {
                Task { _ = await api.postMutations.vote(id: post.id, score: 1, api: api) }
            }.disabled(api.postMutations.busy.contains(post.id))
            Button(LocalizedStringKey(post.vote == -1 ? "post.vote.retractDown" : "post.vote.down"), systemImage: "arrow.down") {
                Task { _ = await api.postMutations.vote(id: post.id, score: -1, api: api) }
            }.disabled(api.postMutations.busy.contains(post.id))
            Divider()
            Button("route.report", systemImage: "exclamationmark.bubble") { navigation.open(.report(ReportTarget(kind: .post, id: post.id))) }
            Button("route.flag", systemImage: "flag") { navigation.open(.flag(post.id)) }
        }
    }
}

struct PostContextPreview: View {
    let post: Post
    let cache: MediaCacheService
    let blocked: Bool
    let fileState: PostFileState?
    private var preview: Post {
        // Strip fallback sources: a menu preview must never fetch an original.
        var value = Post(id: post.id, previewURL: post.previewURL, fileURL: nil, mediaVariants: [])
        value.width = post.width; value.height = post.height; value.score = post.score
        value.rating = post.rating; value.favorited = post.favorited; value.isDeleted = post.isDeleted
        return value
    }
    var body: some View {
        PostTile(post: preview, cache: cache, blocked: blocked, fileState: fileState, square: false, showInfo: true)
            .frame(width: 260).frame(maxHeight: 350).clipped()
    }
}
