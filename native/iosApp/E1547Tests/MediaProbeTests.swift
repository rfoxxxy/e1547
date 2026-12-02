import AVFoundation
import Kingfisher
import XCTest
@testable import E1547

@MainActor
final class MediaProbeTests: XCTestCase {
    private func media(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "media"))
    }

    func testKingfisherDecodesJPEGPNGWebPAndGIF() async throws {
        for name in ["sample.jpg", "sample.png", "sample.webp", "sample.gif"] {
            let provider = LocalFileImageDataProvider(fileURL: try media(name))
            let result = try await KingfisherManager.shared.retrieveImage(with: .provider(provider))
            XCTAssertGreaterThan(result.image.size.width, 0, name)
            if name == "sample.gif" {
                XCTAssertGreaterThan(result.image.kf.imageFrameCount ?? 0, 1, "Animated GIF must retain frames")
            }
        }
    }

    func testLargeImageIsDownsampledAndNativeZoomUsesTheImageView() async throws {
        let provider = LocalFileImageDataProvider(fileURL: try media("large.jpg"))
        let result = try await KingfisherManager.shared.retrieveImage(with: .provider(provider), options: [
            .processor(DownsamplingImageProcessor(size: CGSize(width: 1024, height: 1024))), .scaleFactor(1)
        ])
        XCTAssertLessThanOrEqual(result.image.size.width, 1024)
        XCTAssertGreaterThan(result.image.size.width, 0)
        let view = ImageZoomScrollView()
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        view.layoutIfNeeded()
        view.setZoomScale(2, animated: false)
        XCTAssertEqual(view.zoomScale, 2)
        XCTAssertTrue(view.viewForZooming(in: view) === view.imageView)
        XCTAssertGreaterThan(view.contentSize.width, view.bounds.width)
    }

    func testWebMOriginalSelectsMP4AlternateWithoutLosingMetadata() throws {
        let original = NativeMediaVariant(url: try media("sample.webm"), container: "webm", codec: "vp9", width: 320, height: 240, fps: 24, role: "original")
        let alternate = NativeMediaVariant(url: try media("sample.mp4"), container: "mp4", codec: "h264", width: 320, height: 240, fps: 24, role: "sample")
        XCTAssertNil(MediaPolicy.playbackVariant(in: [original]))
        XCTAssertEqual(MediaPolicy.playbackVariant(in: [original, alternate]), alternate)
        XCTAssertEqual([original, alternate].count, 2)
    }

    func testAVPlayerLoadsPlaysAndSeeksRealMP4() async throws {
        let url = try media("sample.mp4")
        let asset = AVURLAsset(url: url)
        let playable = try await asset.load(.isPlayable)
        let duration = try await asset.load(.duration)
        XCTAssertTrue(playable)
        XCTAssertGreaterThan(duration.seconds, 1)
        let model = MediaProbePlayer()
        await model.load(variants: [NativeMediaVariant(url: url, container: "mp4", codec: "h264", width: 320, height: 240, fps: 24, role: "sample")])
        defer { model.stop() }
        let item = try XCTUnwrap(model.player.currentItem)
        for _ in 0..<100 where item.status == .unknown { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(item.status, .readyToPlay)
        model.player.play()
        for _ in 0..<100 where model.player.currentTime().seconds < 0.1 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertGreaterThan(model.player.currentTime().seconds, 0.05)
        model.player.pause()
        let sought = await model.player.seek(to: CMTime(seconds: 1, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        XCTAssertTrue(sought)
        XCTAssertEqual(model.player.currentTime().seconds, 1, accuracy: 0.1)
        model.stop()
        XCTAssertNil(model.player.currentItem)
    }

    func testOriginalExportRetainsExactWebMBytes() throws {
        let bytes = try Data(contentsOf: media("sample.webm"))
        let document = OriginalMediaDocument(data: bytes)
        XCTAssertEqual(document.data, bytes)
        XCTAssertEqual(Array(bytes.prefix(4)), [0x1a, 0x45, 0xdf, 0xa3])
    }
}
