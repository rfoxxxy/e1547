import SwiftUI

/// Primary flow actions use large, native controls and grow with Dynamic Type.
struct FlowActionButton: View {
    let title: LocalizedStringKey
    var primary = true
    var glassIdentity: String?
    var namespace: Namespace.ID?
    var reduceMotion = false
    var accent: Color = .orange
    let action: () -> Void
    private var button: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
    }
    @ViewBuilder var body: some View {
        if #available(iOS 26.0, *) {
            if let glassIdentity, let namespace {
                Button(action: action) {
                    Text(title).font(.headline).multilineTextAlignment(.center)
                        .contentTransition(.opacity)
                        .padding(.horizontal, 20).padding(.vertical, 12)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(primary ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
                .glassEffect(primary ? .regular.tint(accent).interactive() : .regular.interactive(), in: .capsule)
                .glassEffectID(glassIdentity, in: namespace)
                .glassEffectTransition(reduceMotion ? .identity : .matchedGeometry)
            } else if primary { button.buttonStyle(.glassProminent) }
            else { button.buttonStyle(.glass) }
        } else {
            if primary { button.buttonStyle(.borderedProminent) }
            else { button.buttonStyle(.bordered) }
        }
    }
}

struct FlowFooter<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(.horizontal, 24).padding(.vertical, 12)
            .frame(maxWidth: .infinity)
    }
}

extension View {
    @ViewBuilder func flowFooter<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: .bottom, spacing: 0) { FlowFooter(content: content) }
                .scrollEdgeEffectHidden(true, for: .bottom)
        } else {
            safeAreaInset(edge: .bottom) { FlowFooter(content: content) }
        }
    }
}
