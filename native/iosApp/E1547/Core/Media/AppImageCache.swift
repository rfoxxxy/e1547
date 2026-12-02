import Foundation
import Kingfisher
import Observation

/// The app cache inventory includes removed identities and is available even
/// when no account can authenticate. Durable downloads are outside these paths.
@MainActor @Observable final class AppImageCache {
    static let shared = AppImageCache()
    private(set) var diskBytes: UInt64?
    private(set) var memoryBytes = 0
    private(set) var isMeasuring = false
    private(set) var isClearing = false
    private(set) var measurementFailed = false
    private(set) var clearFailed = false
    var isBusy: Bool { isMeasuring || isClearing }
    var failed: Bool { measurementFailed || clearFailed }
    private let root: URL
    private let disk: DiskOperations
    private var live: [WeakService] = []
    private struct WeakService { weak var value: MediaCacheService? }
    nonisolated private static let prefix = "com.onevcat.Kingfisher.ImageCache.identity."

    struct DiskOperations: Sendable {
        let measure: @Sendable (URL) throws -> UInt64
        let clear: @Sendable (URL) throws -> Void
        static let live = fileSystem(fileManager: { FileManager() })

        static func fileSystem(fileManager: @escaping @Sendable () -> FileManager) -> Self {
            DiskOperations(measure: AppImageCache.diskSize, clear: { root in
                try AppImageCache.clearDisk(root: root, fileManager: fileManager())
            })
        }
    }

    init(root: URL = URL.cachesDirectory, disk: DiskOperations = .live) {
        self.root = root
        self.disk = disk
    }

    func register(_ service: MediaCacheService) {
        live.removeAll { $0.value == nil }
        live.append(WeakService(value: service))
    }

    func measure() async {
        // One inventory operation owns the result at a time. A clear always
        // measures again before releasing this gate, including after failure.
        guard !isBusy, !Task.isCancelled else { return }
        isMeasuring = true
        defer { isMeasuring = false }
        updateMemorySize()
        let root = root, disk = disk
        let worker = Task.detached(priority: .utility) { try disk.measure(root) }
        do {
            let bytes = try await withTaskCancellationHandler {
                let bytes = try await worker.value
                try Task.checkCancellation()
                return bytes
            } onCancel: { worker.cancel() }
            diskBytes = bytes
            measurementFailed = false
        } catch is CancellationError {
            // Navigation cancellation must not publish an obsolete result.
        } catch {
            diskBytes = nil
            measurementFailed = true
        }
    }

    func clear() async {
        guard !isBusy, !Task.isCancelled else { return }
        isClearing = true
        clearFailed = false
        defer { isClearing = false }
        let services = live.compactMap(\.value)
        for service in services {
            service.cancelDownloads()
            service.cache.clearMemoryCache()
        }
        let root = root, disk = disk
        let worker = Task.detached(priority: .utility) { try disk.clear(root) }
        do {
            try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: { worker.cancel() }
        } catch {
            clearFailed = true
        }
        // A partially completed or cancelled clear still needs an actual size.
        // This finishing measurement is independent of the caller's lifetime.
        do {
            diskBytes = try await Task.detached(priority: .utility) { try disk.measure(root) }.value
            measurementFailed = false
        } catch {
            diskBytes = nil
            measurementFailed = true
        }
        updateMemorySize()
    }

    private func updateMemorySize() {
        memoryBytes = live.compactMap(\.value).reduce(0) { $0 + $1.cache.memoryStorageCacheCost }
    }

    nonisolated private static func directories(root: URL) throws -> [URL] {
        try contents(of: root).filter { url in
            guard url.lastPathComponent.hasPrefix(prefix),
                  UUID(uuidString: String(url.lastPathComponent.dropFirst(prefix.count))) != nil else { return false }
            do {
                let properties = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return properties.isDirectory == true && properties.isSymbolicLink != true
            } catch where isMissingFile(error) { return false }
        }
    }

    nonisolated private static func contents(of directory: URL) throws -> [URL] {
        try Task.checkCancellation()
        do {
            return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        } catch where isMissingFile(error) { return [] }
    }

    nonisolated private static func diskSize(root: URL) throws -> UInt64 {
        try directories(root: root).reduce(0) { try $0 + directorySize($1) }
    }

    nonisolated private static func directorySize(_ directory: URL) throws -> UInt64 {
        var total: UInt64 = 0
        for file in try contents(of: directory) {
            try Task.checkCancellation()
            do {
                let values = try file.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard values.isSymbolicLink != true else { continue }
                if values.isDirectory == true {
                    total += try directorySize(file)
                } else if values.isRegularFile == true {
                    guard let size = values.fileSize, size >= 0 else { throw CocoaError(.fileReadUnknown) }
                    total += UInt64(size)
                }
            } catch where isMissingFile(error) {
                // Image expiry or an in-flight write can change this inventory.
                continue
            }
        }
        return total
    }

    nonisolated private static func clearDisk(root: URL, fileManager: FileManager) throws {
        var firstFailure: (any Error)?
        for directory in try directories(root: root) {
            try Task.checkCancellation()
            do {
                // Keep every namespace directory, including ones acquired by a
                // new service while clearing. Kingfisher.removeAll removes the
                // directory and a failed recreation permanently disables that
                // backend. Removing entries cannot poison its storageReady flag.
                for item in try contents(of: directory) {
                    try Task.checkCancellation()
                    do {
                        // Use the stored filename, not remove(forKey:), which
                        // would hash it again. Kingfisher's own removeFile only
                        // removes the file: maybeCached permits false positives,
                        // and value(forKey:) treats absent files as cache misses.
                        try fileManager.removeItem(at: item)
                    } catch where isMissingFile(error) {
                        continue
                    } catch {
                        if firstFailure == nil { firstFailure = error }
                    }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if firstFailure == nil { firstFailure = error }
            }
        }
        if let firstFailure { throw firstFailure }
    }

    nonisolated private static func isMissingFile(_ error: any Error) -> Bool {
        let error = error as NSError
        return error.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code)
    }
}
