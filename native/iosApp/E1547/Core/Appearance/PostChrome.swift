import SwiftUI

extension View {
    @ViewBuilder func postBarAppearance() -> some View {
        if #available(iOS 26.0, *) {
            self
        } else {
            toolbarBackground(.bar, for: .navigationBar, .tabBar)
                .toolbarBackgroundVisibility(.visible, for: .navigationBar, .tabBar)
        }
    }
}
