import Kingfisher
import SwiftUI
import UIKit

struct ZoomImageView: UIViewRepresentable {
    let url: URL
    var options: KingfisherOptionsInfo = []
    var cacheKey: String?
    /// A smaller copy already in memory, shown while the original downloads.
    var placeholder: UIImage?
    /// Download progress as Kingfisher reports it: received and expected bytes.
    var onProgress: ((Int64, Int64) -> Void)?
    var onFinished: ((Bool) -> Void)?

    func makeUIView(context: Context) -> ImageZoomScrollView { ImageZoomScrollView() }
    func updateUIView(_ view: ImageZoomScrollView, context: Context) {
        view.onProgress = onProgress; view.onFinished = onFinished
        view.load(url, options: options, cacheKey: cacheKey, placeholder: placeholder)
    }
    static func dismantleUIView(_ view: ImageZoomScrollView, coordinator: ()) {
        view.imageView.kf.cancelDownloadTask()
        view.imageView.stopAnimating()
    }
}

@MainActor
final class ImageZoomScrollView: UIScrollView, UIScrollViewDelegate {
    let imageView = AnimatedImageView()
    private var sourceURL: URL?
    private var sourceCacheKey: String?
    private var previousSize = CGSize.zero
    var onProgress: ((Int64, Int64) -> Void)?
    var onFinished: ((Bool) -> Void)?

    init() {
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 6
        bouncesZoom = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        imageView.contentMode = .scaleAspectFit
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = String(localized: "media.image.accessibility")
        addSubview(imageView)
    }

    required init?(coder: NSCoder) { return nil }

    func load(_ url: URL, options scopedOptions: KingfisherOptionsInfo = [], cacheKey: String? = nil, placeholder: UIImage? = nil) {
        guard sourceURL != url || sourceCacheKey != cacheKey else { return }
        sourceURL = url
        sourceCacheKey = cacheKey
        setZoomScale(1, animated: false)
        imageView.kf.cancelDownloadTask()
        imageView.image = nil
        let source: Source = url.isFileURL
            ? .provider(LocalFileImageDataProvider(fileURL: url))
            : .network(KF.ImageResource(downloadURL: url, cacheKey: cacheKey))
        let animated = url.pathExtension.lowercased() == "gif"
        let options: KingfisherOptionsInfo = animated ? [] : [
            .processor(DownsamplingImageProcessor(size: CGSize(width: 2048, height: 2048))),
            .scaleFactor(1)
        ]
        imageView.kf.setImage(with: source, placeholder: placeholder, options: scopedOptions + options,
                              progressBlock: { [weak self] received, total in self?.onProgress?(received, total) },
                              completionHandler: { [weak self] result in
            guard let self, self.sourceURL == url else { return }
            switch result {
            case .success: self.onFinished?(true)
            case .failure(let error): if !error.isTaskCancelled { self.onFinished?(false) }
            }
        })
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // updateUIView may run with zero bounds; size the zoom content at layout.
        guard bounds.size != previousSize else { return }
        previousSize = bounds.size
        setZoomScale(1, animated: false)
        imageView.frame = CGRect(origin: .zero, size: bounds.size)
        contentSize = bounds.size
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
}
