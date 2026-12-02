import XCTest
import AVFoundation
import AVKit
import UIKit
@testable import E1547

@MainActor final class MediaResourceLoaderTests: XCTestCase {
    private func context(authenticated: Bool = true) -> MediaRequestContext {
        MediaRequestContext(identity: Identity(id: UUID(), host: "http://127.0.0.1:18087", username: authenticated ? "reader" : nil),
                            secrets: IdentitySecrets(apiKey: authenticated ? "test-key" : nil,
                                                     headers: ["X-Private-Key": "fixture", "Cookie": "session=fixture"]))
    }
    private func post(path: String, id: Int64 = 1) throws -> Post {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:18087" + path))
        var post = Post(id: id, previewURL: nil, fileURL: url, mediaVariants: [])
        post.fileExtension = "mp4"
        return post
    }

    func testProtectedRangeMP4DecodesFramesPlaysAndSeeksWithScopedHeaders() async throws {
        // The fixture also serves failed-auth download probes and can outlive
        // this test process. Assert only requests issued by this operation.
        let observationOffset = try await observations().count
        let playback = MediaPlaybackSession()
        // Use the same display-driven AVKit renderer as the product. A pull-only
        // AVPlayerItemVideoOutput stops draining frames once the assertion ends
        // and can leave a subsequent paused seek pending on iOS 18.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let controller = AVPlayerViewController()
        controller.player = playback.player
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            playback.stop()
            controller.player = nil
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKey()
        }
        await playback.load(post: try post(path: "/protected/media/sample.mp4"), context: context())
        XCTAssertEqual(playback.state, .ready)
        let item = try XCTUnwrap(playback.player.currentItem)
        for _ in 0..<150 where !controller.isReadyForDisplay || playback.player.currentTime().seconds < 0.1 {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(controller.isReadyForDisplay, "Protected custom-header MP4 must produce a displayable video frame")
        XCTAssertEqual(item.presentationSize.width, 320)
        XCTAssertGreaterThanOrEqual(playback.player.currentTime().seconds, 0.1, "Displayed video must advance during playback")
        XCTAssertEqual(item.status, .readyToPlay)
        playback.pause()
        let seekCompleted = expectation(description: "Protected MP4 seek completes")
        let outcome = SeekOutcome()
        playback.player.seek(to: CMTime(seconds: 1, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { success in
            Task { @MainActor in outcome.value = success; seekCompleted.fulfill() }
        }
        await fulfillment(of: [seekCompleted], timeout: 5)
        XCTAssertEqual(outcome.value, true)
        XCTAssertEqual(playback.player.currentTime().seconds, 1, accuracy: 0.1)
        let observations = try await observations().dropFirst(observationOffset)
        let requests = observations.filter { $0.path == "/protected/media/sample.mp4" }
        XCTAssertFalse(requests.isEmpty)
        XCTAssertTrue(requests.allSatisfy { $0.hasAuthorization && $0.hasCookie && $0.hasPrivateHeader })
        XCTAssertTrue(requests.contains { $0.range?.hasPrefix("bytes=") == true })
    }

    func testServerIgnoringRangeStillPlaysAndSeeksWithoutWholeFileBuffering() async throws {
        let playback = MediaPlaybackSession()
        defer { playback.stop() }
        await playback.load(post: try post(path: "/protected/media/no-range.mp4"), context: context())
        XCTAssertEqual(playback.state, .ready)
        playback.pause()
        let sought = await playback.player.seek(to: CMTime(seconds: 1, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        XCTAssertTrue(sought)
        XCTAssertEqual(playback.player.currentTime().seconds, 1, accuracy: 0.1)
    }

    func testRedirectStripsEveryScopedHeaderBeforeOtherOrigin() async throws {
        let observationOffset = try await observations().count
        let playback = MediaPlaybackSession()
        defer { playback.stop() }
        await playback.load(post: try post(path: "/protected/media/redirect.mp4"), context: context())
        XCTAssertEqual(playback.state, .ready)
        let records = try await observations().dropFirst(observationOffset)
        let redirected = records.filter { $0.path == "/media/sample.mp4" && $0.host == "localhost:18087" }
        XCTAssertFalse(redirected.isEmpty)
        XCTAssertTrue(redirected.allSatisfy { !$0.hasAuthorization && !$0.hasCookie && !$0.hasPrivateHeader })
    }

    func testStopDuringSlowLoadingDoesNotResurrectPlayer() async throws {
        let playback = MediaPlaybackSession()
        let post = try post(path: "/protected/media/slow.mp4")
        let context = context()
        let task = Task { await playback.load(post: post, context: context) }
        try await Task.sleep(for: .milliseconds(40))
        playback.stop(); task.cancel()
        await task.value
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(playback.state, .idle); XCTAssertNil(playback.player.currentItem)
    }

    func testOriginalDownloadPreservesBytesAndSurvivesCacheClear() async throws {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:18087/media/sample.webm"))
        let context = context()
        let file = try await OriginalFileTransfer.download(url: url, filename: "original.webm", context: context)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let reference = try XCTUnwrap(Bundle.main.url(forResource: "sample.webm", withExtension: nil, subdirectory: "media"))
        let bytes = try Data(contentsOf: reference)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let cache = MediaCacheService(identity: context.identity, secrets: context.secrets)
        await cache.clear()
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testContentRangeParserRejectsInconsistentServerRanges() {
        XCTAssertEqual(MediaResourceLoader.parseContentRange("bytes 10-19/100")?.start, 10)
        XCTAssertEqual(MediaResourceLoader.parseContentRange("bytes 10-19/100")?.total, 100)
        for raw in ["bytes */100", "bytes 20-10/100", "bytes 10-100/100", "bytes -1-10/100", "garbage"] {
            XCTAssertNil(MediaResourceLoader.parseContentRange(raw))
        }
    }

    private struct Observation: Decodable {
        let path: String
        let host: String
        let range: String?
        let hasAuthorization: Bool
        let hasCookie: Bool
        let hasPrivateHeader: Bool
    }
    private func observations() async throws -> [Observation] {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:18087/__observations"))
        let (data, _) = try await URLSession.shared.data(from: url)
        return try JSONDecoder().decode([Observation].self, from: data)
    }
}

@MainActor private final class SeekOutcome { var value: Bool? }
