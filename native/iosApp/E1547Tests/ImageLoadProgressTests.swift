import XCTest
import Kingfisher
@testable import E1547

/// Reference `ImageLoadOverlay` (8b957c24): a determinate bar while the size is known.
@MainActor final class ImageLoadProgressTests: XCTestCase {
    func testKnownSizesFillTheBarAndUnknownSizesRunIndeterminate() {
        XCTAssertEqual(ImageLoadProgress.of(received: 0, total: 200), .determinate(0))
        XCTAssertEqual(ImageLoadProgress.of(received: 50, total: 200), .determinate(0.25))
        XCTAssertEqual(ImageLoadProgress.of(received: 200, total: 200), .determinate(1))
        XCTAssertEqual(ImageLoadProgress.of(received: 300, total: 200), .determinate(1), "A body longer than announced stays full")
        XCTAssertEqual(ImageLoadProgress.of(received: 100, total: 0), .indeterminate)
        XCTAssertEqual(ImageLoadProgress.of(received: 100, total: -1), .indeterminate, "URLSession reports an unknown length as -1")
    }

    func testTheBarSitsOnTheTopEdgeOfTheFittedImage() {
        XCTAssertEqual(ImageLoadProgress.fittedTop(box: CGSize(width: 400, height: 800), content: CGSize(width: 1000, height: 1000)), 200)
        XCTAssertEqual(ImageLoadProgress.fittedTop(box: CGSize(width: 400, height: 800), content: CGSize(width: 500, height: 2000)), 0,
                       "A tall image fills the box height")
        XCTAssertEqual(ImageLoadProgress.fittedTop(box: CGSize(width: 400, height: 300), content: CGSize(width: 400, height: 300)), 0)
        XCTAssertEqual(ImageLoadProgress.fittedTop(box: CGSize(width: 400, height: 800), content: .zero), 0, "Unknown dimensions keep the box top")
        XCTAssertEqual(ImageLoadProgress.patience, .milliseconds(250), "Android and the reference wait 250 ms")
        XCTAssertEqual(ImageLoadProgress.height, 3)
    }

    /// The grid's downsampled thumbnail (or the detail's sample) stands in while the original downloads.
    func testTheOriginalStartsFromTheThumbnailAlreadyInMemory() async throws {
        let identity = Identity(id: UUID(), host: "https://e926.net", username: nil)
        let service = MediaCacheService(identity: identity, secrets: IdentitySecrets())
        defer { service.cache.clearMemoryCache() }
        var post = Post(id: 7, previewURL: URL(string: "https://static.example/preview/7.jpg"),
                        fileURL: URL(string: "https://static.example/7.png"), mediaVariants: [])
        post.sampleURL = URL(string: "https://static.example/sample/7.jpg")
        XCTAssertNil(service.cachedPreview(for: post))
        let thumbnail = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }
        let grid = DownsamplingImageProcessor(size: CGSize(width: 1024, height: 1024))
        try await service.cache.store(thumbnail, forKey: service.resource(post.previewURL!).cacheKey,
                                      options: KingfisherParsedOptionsInfo([.processor(grid)]), toDisk: false)
        XCTAssertTrue(service.cachedPreview(for: post) === thumbnail, "The grid tile's cache entry")
        let sample = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in }
        try await service.cache.store(sample, forKey: service.resource(post.sampleURL!).cacheKey, toDisk: false)
        XCTAssertTrue(service.cachedPreview(for: post) === sample, "The detail's larger sample wins")
    }
}
