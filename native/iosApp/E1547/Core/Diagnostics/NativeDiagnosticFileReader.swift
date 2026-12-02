import Foundation

/// Used only inside NativeDiagnostics, never on the main actor. Normal pages are
/// 256 KiB. A single oversized line is assembled in chunks so it is not silently
/// lost at a page boundary. Incomplete writes remain behind the next-page cursor.
final class NativeDiagnosticFileReader {
    private let handle: FileHandle
    let length: UInt64
    private let redactor = NativeDiagnosticRedactor()
    private let decoder = NativeDiagnosticEntry.decoder()

    init(url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        do { length = try handle.seekToEnd() }
        catch { try? handle.close(); throw error }
    }

    func close() { try? handle.close() }

    func previousPage(before boundary: UInt64) throws -> NativeDiagnosticPage {
        let boundary = min(boundary, length)
        guard boundary > 0 else { return NativeDiagnosticPage(entries: [], startOffset: 0, endOffset: 0) }
        var from = boundary
        var bytes = Data()
        var firstComplete = 0
        while from > 0 {
            let start = from > UInt64(NativeDiagnostics.pageBytes) ? from - UInt64(NativeDiagnostics.pageBytes) : 0
            let prefix = try read(from: start, count: Int(from - start))
            bytes.insert(contentsOf: prefix, at: 0)
            from = start
            if from == 0 { firstComplete = 0; break }
            let prior = try read(from: from - 1, count: 1)
            if prior.first == 0x0a { firstComplete = 0; break }
            // Exclude the partial first line, but keep extending backward when
            // that would leave no complete line (including oversized entries).
            if let first = bytes.firstIndex(of: 0x0a), first + 1 < bytes.count,
               bytes[(first + 1)...].contains(0x0a) { firstComplete = first + 1; break }
        }
        return parse(bytes, from: from, startingAt: firstComplete)
    }

    func nextPage(after boundary: UInt64) throws -> NativeDiagnosticPage {
        let boundary = min(boundary, length)
        var bytes = Data(), cursor = boundary
        while cursor < length {
            let count = Int(min(UInt64(NativeDiagnostics.pageBytes), length - cursor))
            let chunk = try read(from: cursor, count: count)
            guard !chunk.isEmpty else { break }
            bytes.append(chunk); cursor += UInt64(chunk.count)
            if bytes.contains(0x0a) { break }
        }
        return parse(bytes, from: boundary, startingAt: 0)
    }

    private func read(from offset: UInt64, count: Int) throws -> Data {
        try handle.seek(toOffset: offset)
        return try handle.read(upToCount: count) ?? Data()
    }

    private func parse(_ bytes: Data, from offset: UInt64, startingAt start: Int) -> NativeDiagnosticPage {
        var cursor = start
        var entries: [NativeDiagnosticEntry] = []
        var offsets: [UUID: UInt64] = [:]
        for index in start..<bytes.count where bytes[index] == 0x0a {
            if let entry = try? decoder.decode(NativeDiagnosticEntry.self, from: bytes[cursor..<index]), entry.version == 1 {
                entries.append(redactor.redact(entry))
                offsets[entry.id] = offset + UInt64(cursor)
            }
            cursor = index + 1
        }
        return NativeDiagnosticPage(entries: entries, startOffset: offset + UInt64(start), endOffset: offset + UInt64(cursor), entryOffsets: offsets)
    }
}
