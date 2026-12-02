import Foundation
import Observation

@MainActor @Observable final class DatabaseSizeModel {
    enum State: Equatable {
        case calculating
        case measured(Int64)
        case unavailable
    }

    private(set) var state = State.calculating
    private var generation = 0
    private let measurement: @Sendable ([URL]) throws -> Int64

    init(measurement: @escaping @Sendable ([URL]) throws -> Int64 = DatabaseSizeMeasurement.totalBytes) {
        self.measurement = measurement
    }

    func measure(storeURLs: [URL]) async {
        generation += 1
        let request = generation, measurement = measurement
        state = .calculating
        let worker = Task.detached(priority: .utility) { try measurement(storeURLs) }
        do {
            let bytes = try await withTaskCancellationHandler {
                let bytes = try await worker.value
                try Task.checkCancellation()
                return bytes
            } onCancel: { worker.cancel() }
            guard request == generation else { return }
            state = .measured(bytes)
        } catch {
            guard request == generation else { return }
            state = .unavailable
        }
    }
}

enum DatabaseSizeMeasurement {
    nonisolated static func totalBytes(storeURLs: [URL]) throws -> Int64 {
        try totalBytes(storeURLs: storeURLs, fileSize: fileSize)
    }

    nonisolated static func totalBytes(storeURLs: [URL], fileSize: (URL) throws -> Int64) throws -> Int64 {
        // Several configurations may refer to one store. A path that is also
        // configured as a main store must remain required, even if it is named
        // like another store's optional SQLite sidecar.
        var files: [URL: Bool] = [:]
        for store in storeURLs {
            let store = store.standardizedFileURL.resolvingSymlinksInPath()
            for suffix in ["", "-wal", "-shm"] {
                let url = URL(fileURLWithPath: store.path + suffix).standardizedFileURL.resolvingSymlinksInPath()
                files[url] = files[url, default: false] || suffix.isEmpty
            }
        }
        var total: Int64 = 0
        for (url, required) in files {
            try Task.checkCancellation()
            do {
                total += try fileSize(url)
            } catch {
                let failure = error as NSError
                let missing = failure.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(failure.code)
                guard !required && missing else { throw error }
            }
        }
        return total
    }

    nonisolated private static func fileSize(_ url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size >= 0 else {
            throw CocoaError(.fileReadUnknown)
        }
        return Int64(size)
    }
}
