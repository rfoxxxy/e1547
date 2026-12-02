import SwiftUI
import Observation

/// Each post list owns its vertical position. Insets can change when the
/// keyboard or native navigation bars appear without replacing that list.
@MainActor @Observable final class NativePostSearchViewport {
    private(set) var offsetY: CGFloat = 0
    var position = ScrollPosition(y: 0)
    func record(_ offset: CGFloat) {
        guard offset.isFinite else { return }
        offsetY = max(0, offset)
    }
    func restore() { position.scrollTo(y: offsetY) }
    func reset() { offsetY = 0; position.scrollTo(y: 0) }
}

private struct NativePostSearchViewportModifier: ViewModifier {
    @Bindable var viewport: NativePostSearchViewport
    func body(content: Content) -> some View {
        content
            .scrollPosition($viewport.position)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in viewport.record(offset) }
    }
}
extension View {
    @ViewBuilder func nativePostSearchViewport(_ viewport: NativePostSearchViewport?) -> some View {
        if let viewport { modifier(NativePostSearchViewportModifier(viewport: viewport)) }
        else { self }
    }
}
