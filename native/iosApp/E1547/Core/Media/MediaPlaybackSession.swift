import AVFoundation
import Observation

@MainActor @Observable final class MediaPlaybackSession {
    enum State { case idle, loading, ready, unsupported, failed }
    let player = AVPlayer()
    private(set) var state: State = .idle
    private(set) var postID: Int64?
    private(set) var variant: NativeMediaVariant?
    private(set) var generation = UUID()
    private var loopObserver: NSObjectProtocol?
    private var resourceLoader: MediaResourceLoader?
    private var activeAsset: AVURLAsset?
    private var readiness: PendingRequest<Void>?
    private var statusObservation: NSKeyValueObservation?
    private var sceneActive = true
    private var seekTarget: Double?
    private var seekGeneration = UUID()
    private var allowsPlayback = false
    var muted = true { didSet { player.isMuted = muted } }
    var looping = true { didSet { player.actionAtItemEnd = looping ? .none : .pause } }

    static func variants(for post: Post) -> [NativeMediaVariant] {
        var variants = post.mediaVariants
        if post.fileExtension.lowercased() == "mp4", let url = post.fileURL, !variants.contains(where: { $0.url == url }) {
            variants.insert(NativeMediaVariant(url: url, container: "mp4", codec: nil, width: post.width, height: post.height, fps: nil, role: "original"), at: 0)
        }
        return variants.filter { MediaPolicy.playbackVariant(in: [$0]) != nil }
    }

    static func preferredVariant(for post: Post, height: Int) -> NativeMediaVariant? {
        let values = variants(for: post)
        let source = values.first { $0.url == post.fileURL } ?? values.enumerated().max { left, right in
            let a = Double(left.element.width ?? 0) * Double(left.element.height ?? 0)
            let b = Double(right.element.width ?? 0) * Double(right.element.height ?? 0)
            return a == b ? left.offset > right.offset : a < b
        }?.element
        guard height > 0 else { return source }
        let sized = values.filter { ($0.height ?? 0) > 0 }
        return sized.enumerated().min { left, right in
            let a = abs(Double(left.element.height ?? 0) - Double(height))
            let b = abs(Double(right.element.height ?? 0) - Double(height))
            return a == b ? left.offset < right.offset : a < b
        }?.element ?? source
    }

    func load(post: Post, preferred: NativeMediaVariant? = nil, context: MediaRequestContext? = nil) async {
        let selected = preferred ?? Self.variants(for: post).first
        if postID == post.id, selected == variant, state == .ready { return }
        let resumeTime = postID == post.id ? player.currentTime() : .zero
        let resumePlaying = postID != post.id || player.rate > 0
        stop()
        allowsPlayback = resumePlaying && sceneActive
        postID = post.id; variant = selected
        guard let selected, let url = selected.url else { state = .unsupported; return }
        state = .loading
        let generation = generation
        do {
            let asset: AVURLAsset
            if let context, !url.isFileURL {
                let loader = MediaResourceLoader(url: url, context: context)
                resourceLoader = loader; asset = loader.asset()
            } else { asset = AVURLAsset(url: url) }
            activeAsset = asset
            let playable = try await asset.load(.isPlayable)
            try Task.checkCancellation()
            guard self.generation == generation else { return }
            guard playable else { state = .unsupported; return }
            let item = AVPlayerItem(asset: asset)
            player.replaceCurrentItem(with: item)
            player.actionAtItemEnd = looping ? .none : .pause
            player.isMuted = muted
            loopObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { @Sendable [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == generation, self.looping, self.sceneActive, self.player.rate > 0 else { return }
                    // .none retains AVPlayer's native rate at the end. Seeking
                    // restarts the content without issuing Play, so an AVKit or
                    // lifecycle Pause during the seek cannot be overwritten.
                    await self.player.seek(to: .zero)
                }
            }
            if allowsPlayback { player.play() }
            try await waitUntilReady(item, generation: generation)
            if resumeTime.seconds.isFinite && resumeTime.seconds > 0 { await player.seek(to: resumeTime) }
            guard self.generation == generation, !Task.isCancelled else { return }
            state = .ready
            if allowsPlayback { player.play() }
        } catch is CancellationError { if self.generation == generation { stop() } }
        catch { if self.generation == generation { state = .failed } }
    }

    private func waitUntilReady(_ item: AVPlayerItem, generation: UUID) async throws {
        let pending = PendingRequest<Void>()
        readiness = pending
        defer { if readiness === pending { readiness = nil } }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard pending.install(continuation) else { return }
                statusObservation = item.observe(\.status, options: [.initial, .new]) { @Sendable [weak self] item, _ in
                    switch item.status {
                    case .readyToPlay: pending.finish(.success(()))
                    case .failed:
                        pending.finish(.failure(NativeAPIError.transport))
                        Task { @MainActor [weak self] in
                            guard let self, self.generation == generation else { return }
                            self.state = .failed
                        }
                    default: break
                    }
                }
            }
        } onCancel: { pending.cancel() }
    }

    func seek(by seconds: Double) {
        let current = seekTarget ?? player.currentTime().seconds
        guard current.isFinite else { return }
        let duration = player.currentItem?.duration.seconds ?? .infinity
        let target = Self.seekTarget(current: current, delta: seconds, duration: duration)
        seekTarget = target
        let token = UUID(); seekGeneration = token
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { @Sendable [weak self] _ in
            Task { @MainActor [weak self] in if self?.seekGeneration == token { self?.seekTarget = nil } }
        }
    }
    nonisolated static func seekTarget(current: Double, delta: Double, duration: Double) -> Double {
        max(0, min(current + delta, duration.isFinite && duration > 0 ? duration : .infinity))
    }
    func setSceneActive(_ active: Bool) {
        sceneActive = active
        if !active { pause() }
        // Foregrounding alone never resumes. Native Play owns the player rate.
    }
    func pause() { allowsPlayback = false; player.pause() }
    func stop() {
        generation = UUID(); seekGeneration = UUID(); seekTarget = nil; allowsPlayback = false
        readiness?.cancel(); readiness = nil
        statusObservation?.invalidate(); statusObservation = nil
        player.pause(); player.replaceCurrentItem(with: nil)
        activeAsset?.cancelLoading(); activeAsset = nil
        resourceLoader?.close(); resourceLoader = nil
        if let loopObserver { NotificationCenter.default.removeObserver(loopObserver) }; loopObserver = nil
        postID = nil; variant = nil; state = .idle
    }
}
