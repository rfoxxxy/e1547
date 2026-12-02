import XCTest
import SwiftUI
import Observation
@testable import E1547

@MainActor final class PostGalleryTests: XCTestCase {
    func testPushedGalleryDisplaysSelectedPageAndTracksSubsequentSelection() async throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Exercises the iOS 26 scroll-based gallery") }
        let defaultsName = "e1547.gallery.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let store = try IdentityStore(container: NativeSchema.container(inMemory: true),
                                      vault: GalleryVault(), defaults: defaults)
        let identity = try store.save(id: nil, host: "http://127.0.0.1:18087", username: nil, secrets: IdentitySecrets())
        let session = AccountSession(store: store)
        session.activate(identity)
        defer { session.api?.close() }
        for _ in 0..<150 where session.state != .ready { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(session.state, .ready)
        _ = try XCTUnwrap(session.mediaCache)
        let model = PostsModel(service: GalleryPosts(), sessionID: session.generation, query: "", blacklist: "", limit: 75)
        model.loadMore(); await model.waitForLoading()
        let presentation = GalleryPresentation()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView:
            GalleryHarness(presentation: presentation, session: session))
        window.makeKeyAndVisible()
        defer {
            model.cancel()
            window.isHidden = true; window.rootViewController = nil
            previousKeyWindow?.makeKey()
        }
        window.layoutIfNeeded()
        await Task.yield()
        model.selectedID = 102
        presentation.path.append(.gallery(PostGalleryRoute(initialPostID: 102, model: model)))
        _ = try await waitForPage(index: 1, in: window)
        XCTAssertEqual(model.selectedID, 102)

        // The rendered offset must agree with selection. A correct title alone
        // missed the original bug, which kept showing the first post's image.
        model.selectedID = 103
        _ = try await waitForPage(index: 2, in: window)
        XCTAssertEqual(model.selectedID, 103)
        presentation.path.append(.comments(103))
        try await waitForTitle(String(localized: "comments.title \(Int64(103))"), in: window)
        XCTAssertEqual(presentation.path.count, 2, "Opening comments must not re-present the gallery above them")
        session.activate(identity)
        for _ in 0..<150 where session.state != .ready {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(session.state, .ready)
        XCTAssertEqual(presentation.path.count, 2, "Same-account recovery must retain the gallery and its child route")
        try await waitForTitle(String(localized: "comments.title \(Int64(103))"), in: window)
        presentation.path.removeLast()
        try await waitForTitle(String(localized: "post.title \(Int64(103))"), in: window)
        _ = try await waitForPage(index: 2, in: window)
        XCTAssertEqual(model.sessionID, session.generation, "Returning to the gallery reconnects its native data source")
    }

    private func waitForPage(index: Int, in window: UIWindow) async throws -> UIScrollView {
        var found: UIScrollView?
        for _ in 0..<150 {
            window.layoutIfNeeded()
            found = scrollViews(in: window).first { $0.bounds.width > 0 && $0.contentSize.width > $0.bounds.width * 2 }
            if let found, abs(found.contentOffset.x - CGFloat(index) * found.bounds.width) < 1 { return found }
            try await Task.sleep(for: .milliseconds(20))
        }
        let pager = try XCTUnwrap(found, "The displayed gallery must create a horizontal pager")
        XCTAssertEqual(pager.contentOffset.x, CGFloat(index) * pager.bounds.width, accuracy: 1)
        return pager
    }
    private func scrollViews(in view: UIView) -> [UIScrollView] {
        ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap { scrollViews(in: $0) }
    }
    private func waitForTitle(_ title: String, in window: UIWindow) async throws {
        var actual: String?
        for _ in 0..<150 {
            window.layoutIfNeeded()
            actual = navigationController(in: window.rootViewController)?.navigationBar.topItem?.title
            if actual == title { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(actual, title)
    }
    private func navigationController(in controller: UIViewController?) -> UINavigationController? {
        guard let controller else { return nil }
        return (controller as? UINavigationController) ?? controller.children.compactMap { navigationController(in: $0) }.first
    }
}

@MainActor @Observable private final class GalleryPresentation { var path: [AppRoute] = [] }

private struct GalleryHarness: View {
    @Bindable var presentation: GalleryPresentation
    let session: AccountSession
    var body: some View {
        NavigationStack(path: $presentation.path) {
            Color.clear.navigationTitle("Gallery fixture")
                .navigationDestination(for: AppRoute.self) { route in
                    RouteView(route: route, store: session.identityStore, session: session)
                }
        }
        .environment(\.nativeContentNavigation, NativeContentNavigation(open: { presentation.path.append($0) }))
    }
}

@MainActor private final class GalleryPosts: PostServing {
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
        let posts: [Post] = page == 1 ? (101...103).map { id in
            var post = Post(id: Int64(id), previewURL: nil, fileURL: nil, mediaVariants: [])
            post.width = 300; post.height = 200
            return post
        } : []
        return PostPage(posts: posts, page: page, rawCount: posts.count)
    }
    func post(id: Int64) async throws -> Post { Post(id: id, previewURL: nil, fileURL: nil, mediaVariants: []) }
}

@MainActor private final class GalleryVault: SecretStorage {
    private var values: [UUID: IdentitySecrets] = [:]
    func read(_ identityID: UUID) throws -> IdentitySecrets? { values[identityID] }
    func write(_ secrets: IdentitySecrets, for identityID: UUID) throws { values[identityID] = secrets }
    func remove(_ identityID: UUID) throws { values.removeValue(forKey: identityID) }
}
