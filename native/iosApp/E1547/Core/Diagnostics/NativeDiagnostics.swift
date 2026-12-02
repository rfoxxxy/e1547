import Foundation
import OSLog

struct NativeDiagnosticsConfiguration: Sendable {
    var storageDirectory: URL
    var exportDirectory: URL
    var verbose = false
    var debugBuild: Bool = {
        #if DEBUG
        true
        #else
        false
        #endif
    }()
    var flushInterval: Duration = .seconds(5)
    var consoleEnabled = true
    var consoleSink: (@Sendable (NativeDiagnosticEntry) -> Void)?

    init(storageDirectory: URL, exportDirectory: URL) {
        self.storageDirectory = storageDirectory
        self.exportDirectory = exportDirectory
    }
}

/// This actor is the only owner of diagnostic buffers, file handles and OSLog.
/// Its initializer does no file I/O; fixture selection must precede construction.
actor NativeDiagnostics {
    static let liveLimit = 500
    static let savedTailLimit = 5_000
    static let pageBytes = 256 * 1_024

    private let configuration: NativeDiagnosticsConfiguration
    private let redactor = NativeDiagnosticRedactor()
    private let logger = Logger(subsystem: "me.alexsyw.e1547", category: "Diagnostics")
    private var verbose: Bool
    private var entries: [NativeDiagnosticEntry] = []
    private var pending: [NativeDiagnosticEntry] = []
    private var persistenceFailed = false
    private var currentFileName = "diagnostics-\(UUID().uuidString).jsonl"
    private var flushTask: Task<Void, Never>?
    private var subscribers: [UUID: AsyncStream<NativeDiagnosticSnapshot>.Continuation] = [:]

    init(configuration: NativeDiagnosticsConfiguration) {
        self.configuration = configuration
        verbose = configuration.verbose
    }

    deinit { flushTask?.cancel() }

    func setVerbose(_ enabled: Bool) { verbose = enabled }
    func isEnabled(_ level: NativeDiagnosticLevel) -> Bool {
        level >= .threshold(debugBuild: configuration.debugBuild, verbose: verbose)
    }

    func record(_ level: NativeDiagnosticLevel, source: String, event: String,
                attributes: [String: NativeDiagnosticValue] = [:], error: String? = nil,
                stack: [String] = [], timestamp: Date = .now) {
        guard isEnabled(level) else { return }
        let entry = redactor.redact(NativeDiagnosticEntry(id: UUID(), timestamp: timestamp, level: level,
            source: source, event: event, attributes: attributes, error: error, stack: stack))
        // Nothing downstream sees the unsanitized entry, even when disk writes fail.
        entries.append(entry)
        if entries.count > Self.liveLimit { entries.removeFirst(entries.count - Self.liveLimit) }
        pending.append(entry)
        writeConsole(entry)
        publish()
        if pending.count >= Self.liveLimit { try? flush() }
        scheduleFlush()
    }

    func liveSnapshot() -> NativeDiagnosticSnapshot {
        NativeDiagnosticSnapshot(entries: entries, persistenceFailed: persistenceFailed)
    }

    func updates() -> AsyncStream<NativeDiagnosticSnapshot> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<NativeDiagnosticSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = continuation
        continuation.yield(liveSnapshot())
        continuation.onTermination = { [weak self] _ in Task { await self?.removeSubscriber(id) } }
        return stream
    }

    /// Call on scene backgrounding as well as the normal five-second timer.
    func flush() throws {
        flushTask?.cancel(); flushTask = nil
        guard !pending.isEmpty else { return }
        do {
            try ensureDirectory(configuration.storageDirectory)
            let url = configuration.storageDirectory.appending(path: currentFileName)
            if !FileManager.default.fileExists(atPath: url.path) {
                guard FileManager.default.createFile(atPath: url.path, contents: nil,
                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else {
                    throw NativeDiagnosticsError.storage
                }
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            let previousSize = try handle.seekToEnd()
            let data = try jsonLines(pending)
            do {
                try handle.write(contentsOf: data)
                try handle.synchronize()
            } catch {
                // Retry the same batch without duplicating a partially appended
                // prefix. There is only one writer for this session file.
                try? handle.truncate(atOffset: previousSize)
                throw error
            }
            pending.removeAll(keepingCapacity: true)
            pruneSavedFiles()
            if persistenceFailed { persistenceFailed = false; publish() }
        } catch {
            // A full/unavailable disk must not turn an app log into unbounded RAM.
            pending = Array(pending.suffix(Self.liveLimit))
            persistenceFailed = true
            publish()
            scheduleFlush()
            throw NativeDiagnosticsError.storage
        }
    }

    func savedFiles() throws -> [NativeDiagnosticFile] {
        do {
            try ensureDirectory(configuration.storageDirectory)
            let urls = try FileManager.default.contentsOfDirectory(at: configuration.storageDirectory,
                includingPropertiesForKeys: [.creationDateKey, .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            return try urls.compactMap { url in
                guard isFileName(url.lastPathComponent) else { return nil }
                let values = try url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
                return NativeDiagnosticFile(id: url.lastPathComponent, createdAt: values.creationDate ?? .distantPast,
                    byteCount: Int64(values.fileSize ?? 0), isCurrent: url.lastPathComponent == currentFileName)
            }.sorted { $0.createdAt == $1.createdAt ? $0.id > $1.id : $0.createdAt > $1.createdAt }
        } catch { throw NativeDiagnosticsError.storage }
    }

    func readTail(_ file: NativeDiagnosticFile) throws -> NativeDiagnosticPage {
        try readEarlier(file, before: nil)
    }

    func readEarlier(_ file: NativeDiagnosticFile, before offset: UInt64?) throws -> NativeDiagnosticPage {
        do {
            let reader = try NativeDiagnosticFileReader(url: fileURL(file))
            defer { reader.close() }
            return try reader.previousPage(before: offset ?? reader.length)
        } catch let error as NativeDiagnosticsError { throw error }
        catch { throw NativeDiagnosticsError.storage }
    }

    /// Reads at most one normal page per call. The viewer calls again while at the
    /// newest row, retaining only its latest 5,000 automatically tailed entries.
    func readNext(_ file: NativeDiagnosticFile, after offset: UInt64) throws -> NativeDiagnosticPage {
        do {
            let reader = try NativeDiagnosticFileReader(url: fileURL(file))
            defer { reader.close() }
            if reader.length < offset { return try reader.previousPage(before: reader.length) }
            return try reader.nextPage(after: offset)
        } catch let error as NativeDiagnosticsError { throw error }
        catch { throw NativeDiagnosticsError.storage }
    }

    /// Export takes the actual visible/selected snapshot, never the entire file.
    /// Redact again so even callers constructing entries or older files are safe.
    func export(_ entries: [NativeDiagnosticEntry]) throws -> URL {
        do {
            try ensureDirectory(configuration.exportDirectory)
            let url = configuration.exportDirectory.appending(path: "diagnostics-export-\(UUID().uuidString).jsonl")
            try jsonLines(entries.map(redactor.redact)).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return url
        } catch { throw NativeDiagnosticsError.storage }
    }

    func copyText(_ entries: [NativeDiagnosticEntry]) -> String {
        entries.map { redactor.redact($0).text }.joined(separator: "\n\n")
    }

    func removeExport(_ url: URL) {
        guard url.deletingLastPathComponent().standardizedFileURL == configuration.exportDirectory.standardizedFileURL,
              url.lastPathComponent.hasPrefix("diagnostics-export-"), url.pathExtension == "jsonl" else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// The view supplies the confirmation; removing the active file rotates its
    /// name so subsequent events cannot silently recreate the deleted session.
    func delete(_ file: NativeDiagnosticFile) throws {
        let url = try fileURL(file)
        do { try FileManager.default.removeItem(at: url) }
        catch { throw NativeDiagnosticsError.storage }
        if file.id == currentFileName {
            currentFileName = "diagnostics-\(UUID().uuidString).jsonl"
            pending.removeAll(keepingCapacity: true)
            flushTask?.cancel(); flushTask = nil
            persistenceFailed = false; publish()
        }
    }

    private func fileURL(_ file: NativeDiagnosticFile) throws -> URL {
        guard isFileName(file.id) else { throw NativeDiagnosticsError.invalidFile }
        let url = configuration.storageDirectory.appending(path: file.id)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw NativeDiagnosticsError.invalidFile }
        return url
    }

    private func isFileName(_ value: String) -> Bool {
        guard value.hasPrefix("diagnostics-"), value.hasSuffix(".jsonl") else { return false }
        return UUID(uuidString: String(value.dropFirst("diagnostics-".count).dropLast(".jsonl".count))) != nil
    }

    private func pruneSavedFiles() {
        // Match the original app's retention threshold. Only recognized regular
        // files directly inside this service's directory participate. The active
        // session always occupies one of the ten retained slots, even if its
        // creation date predates a restored or externally copied saved file.
        guard let files = try? savedFiles(), files.count > 50 else { return }
        let active = files.filter(\.isCurrent)
        let newest = files.filter { !$0.isCurrent }.prefix(10 - active.count)
        let retained = Set(active.map(\.id) + newest.map(\.id))
        for file in files where !retained.contains(file.id) {
            guard let url = try? fileURL(file) else { continue }
            // Retention is best effort: a cleanup failure must not report that
            // the just-flushed entries were lost.
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func jsonLines(_ entries: [NativeDiagnosticEntry]) throws -> Data {
        let encoder = NativeDiagnosticEntry.encoder()
        var data = Data()
        for entry in entries { data.append(try encoder.encode(entry)); data.append(0x0a) }
        return data
    }

    private func ensureDirectory(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var directory = directory
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
    }

    private func scheduleFlush() {
        guard flushTask == nil, !pending.isEmpty else { return }
        let interval = configuration.flushInterval
        flushTask = Task { [weak self] in
            do { try await Task.sleep(for: interval) } catch { return }
            guard !Task.isCancelled else { return }
            await self?.flushScheduled()
        }
    }

    private func flushScheduled() { flushTask = nil; try? flush() }
    private func removeSubscriber(_ id: UUID) { subscribers[id] = nil }
    private func publish() { let snapshot = liveSnapshot(); for subscriber in subscribers.values { subscriber.yield(snapshot) } }

    private func writeConsole(_ entry: NativeDiagnosticEntry) {
        guard configuration.consoleEnabled else { return }
        if let sink = configuration.consoleSink { sink(entry); return }
        let message = entry.text
        switch entry.level {
        case .trace, .debug: logger.debug("\(message, privacy: .public)")
        case .info: logger.info("\(message, privacy: .public)")
        case .warning: logger.warning("\(message, privacy: .public)")
        case .error: logger.error("\(message, privacy: .public)")
        }
    }
}
