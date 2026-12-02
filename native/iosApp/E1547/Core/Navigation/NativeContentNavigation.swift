import SwiftUI

struct NativeContentNavigation: Sendable {
    var open: @MainActor @Sendable (AppRoute) -> Void = { _ in }
    var editPost: @MainActor @Sendable (Post) -> Void = { _ in }
}
private struct NativeContentNavigationKey: EnvironmentKey {
    static let defaultValue = NativeContentNavigation()
}
extension EnvironmentValues {
    var nativeContentNavigation: NativeContentNavigation {
        get { self[NativeContentNavigationKey.self] }
        set { self[NativeContentNavigationKey.self] = newValue }
    }
}
extension AppNavigation {
    func push(_ route: AppRoute) {
        switch tab {
        case .browse: browsePath.append(route)
        case .follows: followsPath.append(route)
        case .favorites: favoritesPath.append(route)
        case .library: libraryPath.append(route)
        }
    }
}

struct PostEditorRequest: Identifiable {
    let id = UUID()
    let post: Post
    let identity: Identity
}
