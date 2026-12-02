import SwiftUI

/// Each feed keeps its own query, model and scroll view after its first visit.
struct BrowseFeedsView: View {
    let store: IdentityStore
    let session: AccountSession
    @State private var selectedFeed = BrowseFeed.home
    @State private var openedHot = false
    @State private var selecting = false
    @State private var homeViewport = NativePostSearchViewport()
    @State private var hotViewport = NativePostSearchViewport()
    @Namespace private var selectionHighlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            PostsView(store: store, session: session, initialQuery: session.preferences.homeQuery,
                      isActive: selectedFeed == .home, embeddedFeed: true, persistsHomeQuery: true,
                      sharedSearchViewport: homeViewport)
                .opacity(selectedFeed == .home ? 1 : 0)
                .accessibilityHidden(selectedFeed != .home)
                .allowsHitTesting(selectedFeed == .home)
            if openedHot {
                PostsView(store: store, session: session, initialQuery: "order:rank", title: "route.hot",
                          isActive: selectedFeed == .hot, embeddedFeed: true, sharedSearchViewport: hotViewport)
                    .opacity(selectedFeed == .hot ? 1 : 0)
                    .accessibilityHidden(selectedFeed != .hot)
                    .allowsHitTesting(selectedFeed == .hot)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !selecting {
                if #available(iOS 26.0, *) {
                    ToolbarItem(placement: .topBarLeading) { selector }
                        .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarLeading) { selector }
                }
            }
        }
        .onPreferenceChange(BrowseSelectionActiveKey.self) { selecting = $0 }
    }

    private var selector: some View {
        HStack(spacing: 18) {
            feedButton(.home, title: "browse.home")
            feedButton(.hot, title: "route.hot")
        }
        .fixedSize(horizontal: true, vertical: false)
        .geometryGroup()
        .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: selectedFeed)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("tab.browse")
        .accessibilityIdentifier("browse.feeds")
    }

    private func feedButton(_ feed: BrowseFeed, title: LocalizedStringKey) -> some View {
        Button { feedSelection.wrappedValue = feed } label: {
            ZStack {
                Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(selectedFeed == feed ? Color.primary : Color.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .overlay(alignment: .bottom) {
                    if selectedFeed == feed {
                        Capsule().fill(.tint).frame(width: 22, height: 3)
                            .matchedGeometryEffect(id: "feed-selection", in: selectionHighlight)
                            .padding(.bottom, 1)
                    }
                }
                // Keep the approved iOS 18 visual gap above search inside a
                // full-size hit target. Padding the entire toolbar item moved
                // its AX frame above the screen in landscape.
                .offset(y: legacyLabelOffset)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(feed == .home ? "browse.feed.home" : "browse.feed.hot")
        .accessibilityAddTraits(selectedFeed == feed ? [.isSelected] : [])
    }

    private var legacyLabelOffset: CGFloat {
        if #available(iOS 26.0, *) { 0 } else { -4 }
    }

    private var feedSelection: Binding<BrowseFeed> {
        Binding(get: { selectedFeed }, set: { next in
            guard next != selectedFeed else { return }
            // iOS 18 recreates native top-search content as its owner changes.
            // Turn each user's last offset into an explicit restoration first.
            homeViewport.restore()
            hotViewport.restore()
            if next == .hot { openedHot = true }
            selectedFeed = next
        })
    }
}

private enum BrowseFeed: Hashable { case home, hot }

struct BrowseSelectionActiveKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

