import SwiftUI

struct NativeCollectionLink<Label: View>: View {
    let route: AppRoute
    @ViewBuilder let label: () -> Label
    var body: some View { NavigationLink(value: route, label: label) }
}
