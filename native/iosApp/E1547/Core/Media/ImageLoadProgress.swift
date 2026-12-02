import SwiftUI

/// The reference's image loading bar (8b957c24): after a short patience, a thin bar on the top
/// edge of the fitted image fills with the download, or runs indeterminate while its size is unknown.
enum ImageLoadProgress: Equatable {
    case determinate(Double)
    case indeterminate

    static let patience: Duration = .milliseconds(250)
    static let height: CGFloat = 3

    /// Kingfisher reports a zero or negative total when the server announces no length.
    static func of(received: Int64, total: Int64) -> ImageLoadProgress {
        guard total > 0 else { return .indeterminate }
        return .determinate(min(1, max(0, Double(received) / Double(total))))
    }

    /// Where a contained, centred image starts vertically inside its box.
    static func fittedTop(box: CGSize, content: CGSize) -> CGFloat { fittedRect(box: box, content: content).minY }

    /// The contained, centred image inside its box; the whole box while the dimensions are unknown.
    static func fittedRect(box: CGSize, content: CGSize) -> CGRect {
        guard box.width > 0, box.height > 0, content.width > 0, content.height > 0 else { return CGRect(origin: .zero, size: box) }
        let scale = min(box.width / content.width, box.height / content.height)
        let size = CGSize(width: content.width * scale, height: content.height * scale)
        return CGRect(x: max(0, (box.width - size.width) / 2), y: max(0, (box.height - size.height) / 2), width: size.width, height: size.height)
    }
}

/// The bar placed on the top edge of a contained image of `content` size within the overlaid box.
struct FittedImageLoadBar: View {
    let progress: ImageLoadProgress
    let content: CGSize
    var body: some View {
        GeometryReader { geometry in
            let image = ImageLoadProgress.fittedRect(box: geometry.size, content: content)
            ImageLoadBar(progress: progress)
                .frame(width: image.width)
                .offset(x: image.minX, y: image.minY)
        }
        .allowsHitTesting(false)
    }
}

/// The bar itself, shown only once the load outlasts the patience.
struct ImageLoadBar: View {
    let progress: ImageLoadProgress
    @State private var patient = false
    @State private var sweep = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            if patient {
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.24))
                    switch progress {
                    case .determinate(let fraction):
                        Rectangle().fill(.tint).frame(width: geometry.size.width * fraction)
                    case .indeterminate:
                        if reduceMotion { Rectangle().fill(.tint.opacity(0.6)) }
                        else {
                            Rectangle().fill(.tint).frame(width: geometry.size.width * 0.3)
                                .offset(x: sweep ? geometry.size.width : -geometry.size.width * 0.3)
                                .onAppear {
                                    withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { sweep = true }
                                }
                        }
                    }
                }
                .clipped()
            }
        }
        .frame(height: Self.barHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            try? await Task.sleep(for: ImageLoadProgress.patience)
            patient = true
        }
    }
    private static let barHeight = ImageLoadProgress.height
}
