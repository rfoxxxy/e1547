import Foundation

@MainActor enum NativeTimestamp {
    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let wholeSeconds = ISO8601DateFormatter()

    static func date(_ source: String) -> Date? {
        fractional.date(from: source) ?? wholeSeconds.date(from: source)
    }
    static func display(_ source: String) -> String {
        date(source)?.formatted(date: .abbreviated, time: .shortened) ?? source
    }
    static func compact(_ source: String) -> String {
        date(source)?.formatted(date: .abbreviated, time: .omitted) ?? source
    }
}
