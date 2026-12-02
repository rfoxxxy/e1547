import SwiftUI

struct PostActionsView: View {
    let post: Post
    let session: AccountSession
    @Environment(\.nativeContentNavigation) private var navigation
    @NativePreferenceStorage("posts.upvoteFavorites") private var upvoteFavorites = false
    private var canWrite: Bool { session.state == .ready && session.identity?.username != nil }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                Button { vote(1) } label: {
                    Image(systemName: post.vote == 1 ? "arrow.up.circle.fill" : "arrow.up.circle")
                        .accessibilityLabel(LocalizedStringKey(post.vote == 1 ? "post.vote.retractUp" : "post.vote.up"))
                }.disabled(!canWrite || busy)
                Text(post.score.formatted()).monospacedDigit()
                Button { vote(-1) } label: {
                    Image(systemName: post.vote == -1 ? "arrow.down.circle.fill" : "arrow.down.circle")
                        .accessibilityLabel(LocalizedStringKey(post.vote == -1 ? "post.vote.retractDown" : "post.vote.down"))
                }.disabled(!canWrite || busy)
                Spacer()
                Button {
                    guard let api = session.api else { return }
                    Task { _ = await api.postMutations.favorite(id: post.id, api: api, upvote: upvoteFavorites) }
                } label: { Label(post.favoriteCount.formatted(), systemImage: post.favorited ? "heart.fill" : "heart") }
                    .accessibilityLabel(LocalizedStringKey(post.favorited ? "post.favorite.remove" : "post.favorite.add"))
                    .disabled(!canWrite || busy)
                Menu {
                    Button("post.edit", systemImage: "pencil") { navigation.editPost(post) }.disabled(!canWrite)
                    Toggle("post.favorite.upvote", isOn: $upvoteFavorites)
                    if canWrite {
                        Button("route.report", systemImage: "exclamationmark.bubble") { navigation.open(.report(ReportTarget(kind: .post, id: post.id))) }
                        Button("route.flag", systemImage: "flag") { navigation.open(.flag(post.id)) }
                    }
                } label: { Image(systemName: "ellipsis").accessibilityLabel("post.actions") }
            }
            .font(.title3)
            .buttonStyle(.borderless)
            if let error = session.api?.postMutations.errors[post.id] {
                Text(error.message).font(.footnote).foregroundStyle(.red)
            }
            if !canWrite { Text("post.signInToInteract").font(.footnote).foregroundStyle(.secondary) }
        }
    }
    private var busy: Bool { session.api?.postMutations.busy.contains(post.id) == true }
    private func vote(_ score: Int) {
        guard let api = session.api else { return }
        Task { _ = await api.postMutations.vote(id: post.id, score: score, api: api) }
    }
}
