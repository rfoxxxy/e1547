import SwiftUI

/// Markup parsing owns no network policy. This boundary resolves native links
/// and checks the active account's blacklist before any thumbnail image request.
struct NativeDTextContent: View {
    let text: String
    let session: AccountSession
    @Environment(\.nativeContentNavigation) private var navigation
    @Environment(\.openURL) private var openURL
    var body: some View {
        DTextView(text: text, onOpenLink: open) { reference in
            PolicyCheckedThumbnail(reference: reference, session: session) { navigation.open(.post($0)) }
        }
    }
    private func open(_ value: URL) {
        guard let resolved = NativeContentLink.resolve(value, base: session.identity?.host) else { return }
        if let destination = resolved.route { navigation.open(destination) }
        else { openURL(resolved.url) }
    }
}

private struct PolicyCheckedThumbnail: View {
    let reference: DTextThumbnailReference
    let session: AccountSession
    let open: (Int64) -> Void
    @State private var post: Post?
    @State private var generation: UUID?
    private var blocked: Bool {
        guard let post else { return true }
        return !BlacklistMatcher.deniers(for: post, rules: session.preferences.blacklist.components(separatedBy: .newlines)).isEmpty
    }
    var body: some View {
        if let id = Int64(reference.id), id > 0 {
            Button { open(id) } label: {
                Group {
                    if generation == session.generation, session.state == .ready,
                       let post, !blocked, !post.isDeleted, let cache = session.mediaCache,
                       let url = post.previewURL {
                        cache.image(url).resizable().cancelOnDisappear(true).aspectRatio(contentMode: .fit)
                    } else {
                        Label("post.title \(id)", systemImage: post == nil ? "photo" : blocked ? "eye.slash" : "trash")
                    }
                }.frame(maxWidth: 180, maxHeight: 180)
            }
            .task(id: "\(session.generation)-\(id)-\(session.state == .ready)") {
                post = nil; generation = nil
                guard session.state == .ready, let api = session.api else { return }
                let current = session.generation
                let value = try? await api.post(id: id)
                guard !Task.isCancelled, current == session.generation, session.state == .ready else { return }
                post = value; generation = current
            }
        }
    }
}

enum NativeContentLink {
    static func resolve(_ value: URL, base: String?) -> (url: URL, route: AppRoute?)? {
        let base = base.flatMap(URL.init(string:))
        guard let url = URL(string: value.relativeString, relativeTo: base)?.absoluteURL,
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.user == nil, url.password == nil else { return nil }
        var route: AppRoute?
        if url.host?.lowercased() == base?.host?.lowercased() {
            route = ContentLink(url.absoluteString)?.route
            if route == nil, let base, !base.path.isEmpty, base.path != "/", url.path.hasPrefix(base.path + "/"),
               var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                components.path = String(url.path.dropFirst(base.path.count))
                route = components.url.flatMap { ContentLink($0.absoluteString)?.route }
            }
        }
        return (url, route)
    }
}

/// The wrapper reads its navigation environment inside the surrounding route
/// stack, including modal editors with their own path.
struct NativeDTextEditor: View {
    @Binding var text: String
    let session: AccountSession
    @Environment(\.nativeContentNavigation) private var navigation
    @Environment(\.openURL) private var openURL
    var body: some View {
        DTextEditor(text: $text) { value in
            guard let resolved = NativeContentLink.resolve(value, base: session.identity?.host) else { return }
            if let route = resolved.route { navigation.open(route) } else { openURL(resolved.url) }
        }
    }
}
