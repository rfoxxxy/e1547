import SwiftUI

/// Lives in stable detail content. Context menus should call the queue through
/// their list coordinator so their dismissal cannot destroy operation feedback.
struct SaveOriginalToPhotosButton: View {
    let post: Post
    let session: AccountSession
    var blocked = false
    @State private var busy = false
    @State private var queued = false
    @State private var error: NativeTaskError?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                guard let identity = session.identity, !blocked, !post.isDeleted, !busy else { return }
                busy = true; error = nil
                Task {
                    do {
                        _ = try await session.identityStore.tasks.enqueue(posts: [post], action: .download, identity: identity)
                        if session.identity == identity { queued = true }
                    } catch { if session.identity == identity { self.error = NativeTaskError.classify(error) } }
                    if session.identity == identity { busy = false }
                }
            } label: {
                if busy { ProgressView() }
                else { Label("tasks.action.download", systemImage: "photo.badge.arrow.down") }
            }.disabled(busy || blocked || post.isDeleted || post.fileURL == nil)
            if queued { NavigationLink(value: AppRoute.tasks) { Text("route.tasks") } }
            if let error { Text(error.message).foregroundStyle(.secondary) }
        }
        .onChange(of: session.identity) { busy = false; queued = false; error = nil }
    }
}
