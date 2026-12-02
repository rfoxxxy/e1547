import Foundation

/// Preserve original/alternate metadata; select only an AVPlayer MP4 candidate.
/// A missing codec is allowed because some servers omit it; AVFoundation still
/// validates the actual asset before the UI declares it playable.
enum MediaPolicy {
    static func playbackVariant(in variants: [NativeMediaVariant]) -> NativeMediaVariant? {
        variants.first { variant in
            guard variant.url != nil, variant.container?.lowercased() == "mp4" else { return false }
            guard let codec = variant.codec?.lowercased() else { return true }
            return ["h264", "avc1", "avc", "hevc", "h265", "hvc1", "hev1"].contains(codec)
        }
    }
}

enum ProbeMedia: String, CaseIterable, Identifiable {
    case jpeg = "sample.jpg", png = "sample.png", gif = "sample.gif", webp = "sample.webp", large = "large.jpg"
    var id: String { rawValue }
    var url: URL? { Bundle.main.url(forResource: rawValue, withExtension: nil, subdirectory: "media") }
}
