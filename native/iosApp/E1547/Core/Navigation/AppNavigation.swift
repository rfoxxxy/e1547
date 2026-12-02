import Foundation
import Observation
import SwiftUI

enum AppTab: String, CaseIterable { case browse, follows, favorites, library }
enum AppRoute: Hashable {
    case hot, search(String), subscriptions, pools, pool(Int64), bookmarks, forum, topic(Int64)
    case history, tasks, profile(String), blacklist, settings, about, post(Int64), wiki(String)
    case comments(Int64), reply(Int64), tag(String), report(ReportTarget), flag(Int64), forumSearch(RouteQuery), poolSearch(RouteQuery)
    case gallery(PostGalleryRoute), relatedGallery(RelatedGalleryRoute), timeline, poolLatest(Int64)
    var title: LocalizedStringKey {
        switch self {
        case .hot: "route.hot"
        case .search: "route.search"
        case .subscriptions: "route.subscriptions"
        case .pools, .pool, .poolSearch, .poolLatest: "route.pools"
        case .timeline: "route.timeline"
        case .bookmarks: "route.bookmarks"
        case .forum, .topic, .reply, .forumSearch: "route.forum"
        case .history: "route.history"
        case .tasks: "route.tasks"
        case .profile: "route.profile"
        case .blacklist: "route.blacklist"
        case .settings: "route.settings"
        case .about: "route.about"
        case .post, .gallery, .relatedGallery: "route.post"
        case .wiki: "route.wiki"
        case .tag: "route.tag"
        case .comments: "route.comments"
        case .report: "route.report"
        case .flag: "route.flag"
        }
    }
    var symbol: String {
        switch self {
        case .hot: "flame"
        case .search: "magnifyingglass"
        case .subscriptions: "bell"
        case .pools, .pool, .poolSearch, .poolLatest: "rectangle.stack"
        case .timeline: "clock.arrow.circlepath"
        case .bookmarks: "bookmark"
        case .forum, .topic, .reply, .forumSearch: "bubble.left.and.bubble.right"
        case .history: "clock"
        case .tasks: "arrow.down.circle"
        case .profile: "person.crop.circle"
        case .blacklist: "line.3.horizontal.decrease.circle"
        case .settings: "gearshape"
        case .about: "info.circle"
        case .post, .gallery, .relatedGallery: "photo"
        case .wiki: "book"
        case .tag: "tag"
        case .comments: "bubble.right"
        case .report: "exclamationmark.bubble"
        case .flag: "flag"
        }
    }
}

struct LinkIntent: Equatable {
    let host: String
    let route: AppRoute
    init?(url: URL) {
        guard let host = url.host?.lowercased(), ["https", "http"].contains(url.scheme ?? "") else { return nil }
        guard url.user == nil, url.password == nil, let route = ContentLink(url.absoluteString)?.route else { return nil }
        self.host = host; self.route = route
    }
}

@MainActor @Observable final class AppNavigation {
    var tab: AppTab = .browse
    var browsePath: [AppRoute] = []
    var followsPath: [AppRoute] = []
    var favoritesPath: [AppRoute] = []
    var libraryPath: [AppRoute] = []
    var postEditor: PostEditorRequest?
    var isUnlocked: Bool
    private(set) var pending: LinkIntent?
    private let defaults: UserDefaults
    private let unlockProvider: (() -> Bool)?
    private var mayNavigate: Bool { unlockProvider?() ?? isUnlocked }
    init(defaults: UserDefaults = .standard, isUnlocked: Bool = true, unlockProvider: (() -> Bool)? = nil) {
        self.defaults = defaults; self.isUnlocked = isUnlocked; self.unlockProvider = unlockProvider
        pending = defaults.url(forKey: "navigation.pendingLink").flatMap(LinkIntent.init(url:))
    }
    func receive(_ url: URL) {
        guard let intent = LinkIntent(url: url) else { return }
        pending = intent; defaults.set(url, forKey: "navigation.pendingLink")
    }
    func consume(onboardingComplete: Bool, identity: Identity?) {
        guard onboardingComplete, mayNavigate, let identity, let pending,
              URL(string: identity.host)?.host?.lowercased() == pending.host else { return }
        tab = .browse; browsePath.append(pending.route)
        self.pending = nil; defaults.removeObject(forKey: "navigation.pendingLink")
    }
    func clearPending() { pending = nil; defaults.removeObject(forKey: "navigation.pendingLink") }
    func resetPaths() { browsePath = []; followsPath = []; favoritesPath = []; libraryPath = [] }
    func consumeNotification(onboardingComplete: Bool, store: IdentityStore, session: AccountSession, inbox: NotificationInbox = .shared) {
        guard onboardingComplete, mayNavigate, let intent = inbox.intent else { return }
        guard let identity = store.identities.first(where: { $0.id == intent.identityID }),
              let record = try? store.savedExpressions(for: identity.id).first(where: { $0.id == intent.followID }),
              record.expression == intent.expression else { inbox.clear(); return }
        if store.activeID != identity.id { if store.activate(identity.id) { resetPaths(); session.activate(identity) }; return }
        if session.identity != identity { session.activate(identity); return }
        guard session.state == .ready else { return }
        tab = .follows; followsPath = [record.destination]
        if let postID = intent.postID { followsPath.append(.post(postID)) }
        inbox.clear()
    }
}

enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark, amoled, blue
    var id: String { rawValue }
    var title: LocalizedStringKey { LocalizedStringKey("theme." + rawValue) }
    var colorScheme: ColorScheme? { self == .system ? nil : self == .light ? .light : .dark }
    var tint: Color { self == .blue ? .cyan : .orange }
}
