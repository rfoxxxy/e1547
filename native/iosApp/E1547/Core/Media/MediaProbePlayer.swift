import AVFoundation
import Observation

@MainActor
@Observable
final class MediaProbePlayer {
    enum State { case idle, loading, ready, unsupported, failed }
    private(set) var state: State = .idle
    private(set) var selectedVariant: NativeMediaVariant?
    let player = AVPlayer()

    func load(variants: [NativeMediaVariant]) async {
        stop()
        guard let selected = MediaPolicy.playbackVariant(in: variants), let url = selected.url else {
            state = .unsupported
            return
        }
        selectedVariant = selected
        state = .loading
        do {
            let asset = AVURLAsset(url: url)
            let playable = try await asset.load(.isPlayable)
            try Task.checkCancellation()
            guard playable else { state = .unsupported; return }
            player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
            state = .ready
        } catch is CancellationError {
            stop()
        } catch {
            state = .failed
        }
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        selectedVariant = nil
        state = .idle
    }
}
