import AVFoundation
import AVKit
import UIKit
import XCTest
@testable import E1547

@MainActor final class MediaLifecycleTests: XCTestCase {
    func testQualityChoosesNearestCompatibleHeightAndStableTie() {
        func variant(_ height: Int, _ name: String, container: String = "mp4") -> NativeMediaVariant {
            NativeMediaVariant(url: URL(string: "https://media.example/" + name), container: container, codec: container == "mp4" ? "h264" : "vp9", width: height * 2, height: height, fps: 24, role: "sample")
        }
        let low = variant(360, "low.mp4"), high = variant(720, "high.mp4"), original = variant(1080, "original.mp4")
        var post = Post(id: 1, previewURL: nil, fileURL: original.url, mediaVariants: [low, high, original, variant(480, "unsupported.webm", container: "webm")])
        post.fileExtension = "mp4"; post.width = 2160; post.height = 1080
        XCTAssertEqual(MediaPlaybackSession.preferredVariant(for: post, height: 480), low)
        XCTAssertEqual(MediaPlaybackSession.preferredVariant(for: post, height: 540), low, "Equal distances retain source order")
        XCTAssertEqual(MediaPlaybackSession.preferredVariant(for: post, height: 700), high)
        XCTAssertEqual(MediaPlaybackSession.preferredVariant(for: post, height: 0), original)
        post = Post(id: 1, previewURL: nil, fileURL: URL(string: "https://media.example/original.webm"), mediaVariants: post.mediaVariants)
        post.fileExtension = "webm"
        XCTAssertEqual(MediaPlaybackSession.preferredVariant(for: post, height: 0), original, "Source chooses the largest compatible alternate when original WebM is unsupported")
    }
    func testNativePlayAfterBackgroundPauseLoopsWithoutAutomaticForegroundResume() async throws {
        let playback = MediaPlaybackSession()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let controller = AVPlayerViewController(); controller.player = playback.player
        let window = UIWindow(windowScene: scene); window.rootViewController = controller; window.makeKeyAndVisible()
        defer { playback.stop(); controller.player = nil; window.isHidden = true; window.rootViewController = nil; previous?.makeKey() }
        let url = try XCTUnwrap(Bundle.main.url(forResource: "sample.mp4", withExtension: nil, subdirectory: "media"))
        var post = Post(id: 1, previewURL: nil, fileURL: url, mediaVariants: []); post.fileExtension = "mp4"
        await playback.load(post: post)
        XCTAssertEqual(playback.state, .ready)
        try await waitUntil { controller.isReadyForDisplay && playback.player.currentTime().seconds > 0.1 }
        playback.setSceneActive(false)
        let pausedTime = playback.player.currentTime().seconds
        playback.setSceneActive(true)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(playback.player.rate, 0)
        XCTAssertEqual(playback.player.currentTime().seconds, pausedTime, accuracy: 0.05)
        let item = try XCTUnwrap(playback.player.currentItem)
        let duration = try await item.asset.load(.duration).seconds
        XCTAssertTrue(duration.isFinite && duration > 0.5)
        let sought = await playback.player.seek(to: CMTime(seconds: duration - 0.25, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        XCTAssertTrue(sought)
        let ended = expectation(forNotification: .AVPlayerItemDidPlayToEndTime, object: item)
        playback.player.play() // The native VideoPlayer control uses this boundary.
        await fulfillment(of: [ended], timeout: 5)
        try await waitUntil { playback.player.currentTime().seconds < 0.5 && playback.player.rate > 0 }
        playback.setSceneActive(false)
        NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: item)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(playback.player.rate, 0, "A late end event must not undo a deliberate background pause")
    }
    private func waitUntil(_ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !predicate(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(predicate())
    }
}
