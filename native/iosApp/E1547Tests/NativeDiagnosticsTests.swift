import Foundation
import XCTest
@testable import E1547

@MainActor final class NativeDiagnosticsTests: XCTestCase {
    func testSecretsAreRemovedBeforeLiveConsolePersistenceAndExport() async throws {
        let context = try DiagnosticsTestContext()
        defer { context.remove() }
        let capture = DiagnosticConsoleCapture()
        var configuration = context.configuration
        configuration.consoleEnabled = true
        configuration.consoleSink = { capture.append($0) }
        let diagnostics = NativeDiagnostics(configuration: configuration)
        await diagnostics.record(.error, source: "session=SourceSecret", event:
            "GET https://URLUser:URLPassword@example.test/posts?api_key=QuerySecret&tags=cat password=\"Text Secret\"", attributes: [
                "request": .object([
                    "Authorization": "NestedHeaderSecret", "api%5Fkey": "EncodedKeySecret",
                    "items": .array([.object(["PASSWORD": "ArraySecret", "safe": "kept"])]),
                    "url": "https://AnotherUser:AnotherPassword@example.test/?unknown=UnknownQuerySecret#FragmentSecret"
                ])
            ], error: "Authorization: Bearer HeaderSecret\npassword='Error Secret'\nBearer BearerSecret\napi_key=UnquotedFirst UnquotedRemainder",
            stack: ["cookie: CookieSecret; sibling=CookieTailSecret", "token=StackSecret", "eyJhbGciOiJIUzI1NiJ9.eyJzZWNyZXQiOiJ2YWx1ZSJ9.signature"])
        let snapshot = await diagnostics.liveSnapshot()
        let entry = try XCTUnwrap(snapshot.entries.first)
        try await diagnostics.flush()
        let files = try await diagnostics.savedFiles()
        let file = try XCTUnwrap(files.first)
        let saved = try await diagnostics.readTail(file)
        let export = try await diagnostics.export(snapshot.entries)
        let output = entry.text + capture.entries.map(\.text).joined() + saved.entries.map(\.text).joined()
            + (try String(contentsOf: export, encoding: .utf8))
        for secret in ["SourceSecret", "URLUser", "URLPassword", "QuerySecret", "Text Secret", "NestedHeaderSecret",
                       "EncodedKeySecret", "ArraySecret", "AnotherUser", "AnotherPassword", "UnknownQuerySecret", "FragmentSecret",
                       "HeaderSecret", "Error Secret", "BearerSecret", "UnquotedFirst", "UnquotedRemainder",
                       "CookieSecret", "CookieTailSecret", "StackSecret", "eyJhbGci"] {
            XCTAssertFalse(output.contains(secret), "Credential escaped redaction: \(secret)")
        }
        XCTAssertTrue(output.contains("[redacted]"))
        XCTAssertTrue(output.contains("kept"))
        XCTAssertEqual(capture.entries.count, 1)
        XCTAssertEqual(saved.entries.count, 1)
        await diagnostics.removeExport(export)
        XCTAssertFalse(FileManager.default.fileExists(atPath: export.path))
    }

    func testFreeFormAssignmentsAndEncodedKeysAreRedacted() {
        let redactor = NativeDiagnosticRedactor()
        let input = #"password="spaces and \"escaped\" value" api_key=SecretKey token:SecretToken, login='SecretLogin'; api%5Fkey=EncodedSecret"#
        let result = redactor.text(input)
        for secret in ["spaces and", "escaped", "SecretKey", "SecretToken", "SecretLogin", "EncodedSecret"] {
            XCTAssertFalse(result.contains(secret), result)
        }
        XCTAssertTrue(redactor.text("failure GET /posts?custom=RelativeSecret").contains("[redacted]"))
        XCTAssertFalse(redactor.text("https://OnlyUser@example.test/path").contains("OnlyUser"))
        XCTAssertEqual(redactor.text("request completed status=200 count=12"), "request completed status=200 count=12")
        let nested = redactor.text(#"body={"password":"NestedSecret","message":"token=EmbeddedSecret"} detail='api_key=QuotedSecret'"#)
        for secret in ["NestedSecret", "EmbeddedSecret", "QuotedSecret"] { XCTAssertFalse(nested.contains(secret), nested) }
        XCTAssertEqual(redactor.text("api_key=alpha beta\nstatus=200"), "api_key=[redacted]\nstatus=200")
        XCTAssertEqual(redactor.text("password=alpha, beta; gamma\ncount=2"), "password=[redacted]\ncount=2")
    }

    func testReleaseDebugAndVerboseThresholds() async throws {
        for (debug, verbose, expected) in [(false, false, NativeDiagnosticLevel.info), (true, false, .debug), (false, true, .trace)] {
            let context = try DiagnosticsTestContext()
            defer { context.remove() }
            var configuration = context.configuration
            configuration.debugBuild = debug; configuration.verbose = verbose
            let diagnostics = NativeDiagnostics(configuration: configuration)
            for level in NativeDiagnosticLevel.allCases { await diagnostics.record(level, source: "test", event: level.name) }
            let snapshot = await diagnostics.liveSnapshot()
            XCTAssertEqual(snapshot.entries.map(\.level), NativeDiagnosticLevel.allCases.filter { $0 >= expected })
            await diagnostics.setVerbose(true)
            await diagnostics.record(.trace, source: "test", event: "verbose.enabled")
            let enabled = await diagnostics.liveSnapshot()
            XCTAssertEqual(enabled.entries.last?.level, .trace)
        }
    }

    func testLiveBufferIsBoundedWithoutDiscardingSavedEntries() async throws {
        let context = try DiagnosticsTestContext()
        defer { context.remove() }
        let diagnostics = NativeDiagnostics(configuration: context.configuration)
        for index in 0..<620 { await diagnostics.record(.info, source: "test", event: "entry", attributes: ["index": .integer(Int64(index))]) }
        let live = await diagnostics.liveSnapshot()
        XCTAssertEqual(live.entries.count, 500)
        XCTAssertEqual(live.entries.first?.attributes["index"], .integer(120))
        try await diagnostics.flush()
        let files = try await diagnostics.savedFiles()
        let file = try XCTUnwrap(files.first)
        let saved = try await diagnostics.readTail(file)
        XCTAssertEqual(saved.entries.count, 620)
    }

    func testSavedPagesPreserveEveryUTF8EntryAcrossBoundaries() async throws {
        let context = try DiagnosticsTestContext()
        defer { context.remove() }
        let entries = (0..<7_000).map { diagnosticEntry("message \($0) 🦊 " + String(repeating: "x", count: 40)) }
        let file = try context.write(entries)
        let diagnostics = NativeDiagnostics(configuration: context.configuration)
        var page = try await diagnostics.readTail(file)
        XCTAssertTrue(page.hasEarlier)
        XCTAssertLessThanOrEqual(page.entries.count, 5_000)
        XCTAssertLessThanOrEqual(page.endOffset - page.startOffset, UInt64(NativeDiagnostics.pageBytes))
        var loaded = page.entries
        while page.hasEarlier {
            let previous = page.startOffset
            page = try await diagnostics.readEarlier(file, before: page.startOffset)
            XCTAssertLessThan(page.startOffset, previous)
            loaded.insert(contentsOf: page.entries, at: 0)
        }
        XCTAssertEqual(loaded.map(\.id), entries.map(\.id))
    }

    func testOversizedRecordAndIncompleteFinalWriteAreNotLost() async throws {
        let context = try DiagnosticsTestContext()
        defer { context.remove() }
        let first = diagnosticEntry("first")
        let large = diagnosticEntry(String(repeating: "🦊", count: 80_000))
        let incomplete = diagnosticEntry("last")
        let file = try context.write([first, large])
        let url = context.storage.appending(path: file.id)
        let encoder = NativeDiagnosticEntry.encoder()
        var last = try encoder.encode(incomplete); last.append(0x0a)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd(); try handle.write(contentsOf: last.prefix(last.count / 2))
        let diagnostics = NativeDiagnostics(configuration: context.configuration)
        let tail = try await diagnostics.readTail(file)
        XCTAssertEqual(tail.entries.last?.id, large.id)
        XCTAssertFalse(tail.entries.contains { $0.id == incomplete.id })
        try handle.seekToEnd(); try handle.write(contentsOf: last.suffix(last.count - last.count / 2))
        let next = try await diagnostics.readNext(file, after: tail.endOffset)
        XCTAssertEqual(next.entries.map(\.id), [incomplete.id])
        let empty = try await diagnostics.readNext(file, after: next.endOffset)
        XCTAssertTrue(empty.entries.isEmpty)
        XCTAssertEqual(empty.endOffset, next.endOffset)
    }

    func testStoredAndExportedExternalEntriesAreRedactedAgain() async throws {
        let context = try DiagnosticsTestContext()
        defer { context.remove() }
        let raw = diagnosticEntry("token=OldSecret https://OldUser:OldPassword@example.test/?key=OldQuery")
        let file = try context.write([raw])
        let diagnostics = NativeDiagnostics(configuration: context.configuration)
        let page = try await diagnostics.readTail(file)
        let url = try await diagnostics.export([raw])
        let text = page.entries.map(\.text).joined() + (try String(contentsOf: url, encoding: .utf8))
        for secret in ["OldSecret", "OldUser", "OldPassword", "OldQuery"] { XCTAssertFalse(text.contains(secret)) }
        let copy = await diagnostics.copyText([raw])
        XCTAssertFalse(copy.contains("OldSecret"))
    }

    func testDeletingActiveLogRotatesSessionAndCannotDeleteOutsideStorage() async throws {
        let context = try DiagnosticsTestContext()
        defer { context.remove() }
        let diagnostics = NativeDiagnostics(configuration: context.configuration)
        await diagnostics.record(.info, source: "test", event: "before.deletion")
        try await diagnostics.flush()
        let initialFiles = try await diagnostics.savedFiles()
        let initial = try XCTUnwrap(initialFiles.first)
        try await diagnostics.delete(initial)
        let removedFiles = try await diagnostics.savedFiles()
        XCTAssertTrue(removedFiles.isEmpty)
        await diagnostics.record(.info, source: "test", event: "after.deletion")
        try await diagnostics.flush()
        let nextFiles = try await diagnostics.savedFiles()
        let next = try XCTUnwrap(nextFiles.first)
        XCTAssertNotEqual(next.id, initial.id)
        let page = try await diagnostics.readTail(next)
        XCTAssertEqual(page.entries.map(\.event), ["after.deletion"])
        let outside = NativeDiagnosticFile(id: "../outside.jsonl", createdAt: .now, byteCount: 0, isCurrent: false)
        do { try await diagnostics.delete(outside); XCTFail("A foreign file was accepted") }
        catch NativeDiagnosticsError.invalidFile {} catch { XCTFail("Unexpected error: \(error)") }
    }

    func testAutomaticFlushAndFailureRecovery() async throws {
        let context = try DiagnosticsTestContext()
        defer { context.remove() }
        var configuration = context.configuration
        configuration.flushInterval = .milliseconds(20)
        let diagnostics = NativeDiagnostics(configuration: configuration)
        try Data("occupied".utf8).write(to: context.storage)
        await diagnostics.record(.info, source: "test", event: "recovery")
        do { try await diagnostics.flush(); XCTFail("Expected blocked storage") } catch {}
        let failed = await diagnostics.liveSnapshot()
        XCTAssertTrue(failed.persistenceFailed)
        XCTAssertEqual(failed.entries.count, 1)
        try FileManager.default.removeItem(at: context.storage)
        let until = ContinuousClock.now + .seconds(3)
        var files: [NativeDiagnosticFile] = []
        while files.isEmpty, ContinuousClock.now < until {
            try await Task.sleep(for: .milliseconds(20))
            files = try await diagnostics.savedFiles()
        }
        XCTAssertEqual(files.count, 1)
        let recovered = await diagnostics.liveSnapshot()
        XCTAssertFalse(recovered.persistenceFailed)
        let saved = try await diagnostics.readTail(XCTUnwrap(files.first))
        XCTAssertEqual(saved.entries.map(\.event), ["recovery"])
    }

    func testRetentionKeepsFiftyUntilThresholdThenTenIncludingActiveAndIgnoresForeignFiles() async throws {
        let context = try DiagnosticsTestContext()
        defer { context.remove() }
        for index in 0..<49 {
            let file = try context.write([])
            try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index))],
                ofItemAtPath: context.storage.appending(path: file.id).path)
        }
        let foreign = context.storage.appending(path: "unrelated.jsonl")
        let invalid = context.storage.appending(path: "diagnostics-not-a-uuid.jsonl")
        let outside = context.root.appending(path: "outside.jsonl")
        for url in [foreign, invalid, outside] { try Data("must survive".utf8).write(to: url) }
        let directory = context.storage.appending(path: "diagnostics-\(UUID().uuidString).jsonl", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let symlink = context.storage.appending(path: "diagnostics-\(UUID().uuidString).jsonl")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: outside)

        let diagnostics = NativeDiagnostics(configuration: context.configuration)
        await diagnostics.record(.info, source: "test", event: "active.before.retention")
        try await diagnostics.flush()
        let initial = try await diagnostics.savedFiles()
        XCTAssertEqual(initial.count, 50, "Foreign files, directories and symlinks must not trigger the threshold")
        let active = try XCTUnwrap(initial.first(where: \.isCurrent))
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 100)],
            ofItemAtPath: context.storage.appending(path: active.id).path)
        _ = try context.write([])
        let beforePrune = try await diagnostics.savedFiles()
        XCTAssertEqual(beforePrune.count, 51)
        XCTAssertEqual(beforePrune.last?.id, active.id, "The active file is deliberately the oldest")
        let expected = Set(beforePrune.filter { !$0.isCurrent }.prefix(9).map(\.id) + [active.id])

        await diagnostics.record(.info, source: "test", event: "active.after.retention")
        try await diagnostics.flush()
        let retained = try await diagnostics.savedFiles()
        XCTAssertEqual(retained.count, 10)
        XCTAssertEqual(Set(retained.map(\.id)), expected)
        let page = try await diagnostics.readTail(active)
        XCTAssertEqual(page.entries.map(\.event), ["active.before.retention", "active.after.retention"])
        for url in [foreign, invalid, outside] { XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "must survive") }
        XCTAssertTrue(try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
        XCTAssertTrue(try symlink.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true)
    }

    func testSavedFileBatchDeletesOnlyConfirmedSelectionIncludingCurrentViewer() async throws {
        let context = try DiagnosticsTestContext()
        defer { context.remove() }
        let first = try context.write([diagnosticEntry("first")])
        let second = try context.write([diagnosticEntry("second")])
        let third = try context.write([diagnosticEntry("third")])
        let diagnostics = NativeDiagnostics(configuration: context.configuration)
        await diagnostics.record(.info, source: "test", event: "current")
        let model = DiagnosticFilesModel(diagnostics: diagnostics)
        await model.reload()
        let current = try XCTUnwrap(model.files.first(where: \.isCurrent))
        model.selection = [first.id, current.id]
        model.requestSelectedDeletion()
        let confirmed = model.pendingDeletion
        XCTAssertEqual(Set(confirmed.map(\.id)), [first.id, current.id])
        // A confirmation is a frozen selection even if an input event changes
        // the live selection before the asynchronous deletion starts.
        model.selection = [second.id]
        var callbacks: [String] = []
        await model.delete(confirmed) { callbacks.append($0.id) }
        XCTAssertEqual(Set(model.files.map(\.id)), [second.id, third.id])
        XCTAssertEqual(Set(callbacks), [first.id, current.id])
        XCTAssertEqual(model.selection, [second.id])
        XCTAssertTrue(model.pendingDeletion.isEmpty)
        XCTAssertFalse(model.failed)
        model.selectAll()
        XCTAssertEqual(model.selection, [second.id, third.id])
        await diagnostics.record(.info, source: "test", event: "new.session")
        await model.reload()
        let replacement = try XCTUnwrap(model.files.first(where: \.isCurrent))
        XCTAssertNotEqual(replacement.id, current.id)
    }

    func testSavedFileToggleAllTracksCurrentFilesAndCanClearSelection() async throws {
        let context = try DiagnosticsTestContext()
        defer { context.remove() }
        let first = try context.write([diagnosticEntry("first")])
        let second = try context.write([diagnosticEntry("second")])
        let model = DiagnosticFilesModel(diagnostics: NativeDiagnostics(configuration: context.configuration))
        XCTAssertFalse(model.allSelected)
        await model.reload()
        model.selection = [first.id]
        XCTAssertFalse(model.allSelected)
        model.toggleAll()
        XCTAssertEqual(model.selection, [first.id, second.id])
        XCTAssertTrue(model.allSelected)
        model.toggleAll()
        XCTAssertTrue(model.selection.isEmpty)
        XCTAssertFalse(model.allSelected)
        model.toggleAll()
        let third = try context.write([diagnosticEntry("third")])
        await model.reload()
        XCTAssertFalse(model.allSelected)
        model.toggleAll()
        XCTAssertEqual(model.selection, [first.id, second.id, third.id])
        model.toggleAll()
        XCTAssertTrue(model.selection.isEmpty)
    }

    func testSavedFileSingleDeleteAndPartialBatchFailurePreserveUnselectedFiles() async throws {
        let context = try DiagnosticsTestContext()
        defer { context.remove() }
        let missing = try context.write([diagnosticEntry("missing")])
        let selected = try context.write([diagnosticEntry("selected")])
        let retained = try context.write([diagnosticEntry("retained")])
        let diagnostics = NativeDiagnostics(configuration: context.configuration)
        let model = DiagnosticFilesModel(diagnostics: diagnostics)
        await model.reload()
        model.selection = [retained.id]
        model.requestDeletion(selected)
        XCTAssertEqual(model.pendingDeletion.map(\.id), [selected.id], "Single-file actions do not delete the active selection")
        model.pendingDeletion = []
        model.selection = [missing.id, selected.id]
        model.requestSelectedDeletion()
        let confirmed = model.pendingDeletion
        try await diagnostics.delete(missing)
        var callbacks: [String] = []
        await model.delete(confirmed) { callbacks.append($0.id) }
        XCTAssertTrue(model.failed)
        XCTAssertEqual(callbacks, [selected.id])
        XCTAssertEqual(model.files.map(\.id), [retained.id])
        XCTAssertTrue(model.selection.isEmpty)
        XCTAssertFalse(model.deleting)
    }

    func testReaderSnapshotStaysFixedWhilePausedAndExportsOnlyFilteredSelection() async throws {
        let context = try DiagnosticsTestContext()
        defer { context.remove() }
        let diagnostics = NativeDiagnostics(configuration: context.configuration)
        await diagnostics.record(.info, source: "test", event: "match one")
        await diagnostics.record(.warning, source: "test", event: "match two")
        await diagnostics.record(.error, source: "test", event: "unrelated")
        let model = DiagnosticsModel(diagnostics: diagnostics)
        model.accept(await diagnostics.liveSnapshot())
        model.query = "match"; model.minimumLevel = .warning
        XCTAssertEqual(model.visibleEntries.map(\.event), ["match two"])
        let selected = try XCTUnwrap(model.visibleEntries.first)
        model.selection = [selected.id]
        let before = model.entries.map(\.id)
        for index in 0..<520 { await diagnostics.record(.warning, source: "test", event: "new \(index)") }
        model.accept(await diagnostics.liveSnapshot())
        XCTAssertEqual(model.entries.map(\.id), before, "A paused viewport must keep row identity even when the ring rolls over")
        XCTAssertTrue(model.hasNewEntries)
        await model.export()
        let export = try XCTUnwrap(model.exported?.url)
        let lines = try String(contentsOf: export, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 1)
        let exported = try NativeDiagnosticEntry.decoder().decode(NativeDiagnosticEntry.self, from: Data(lines[0].utf8))
        XCTAssertEqual(exported.id, selected.id)
        await model.showNewest()
        XCTAssertEqual(model.entries.count, 500)
        XCTAssertTrue(model.followingNewest)
        XCTAssertTrue(model.selection.isEmpty)
    }
}

private func diagnosticEntry(_ event: String) -> NativeDiagnosticEntry {
    NativeDiagnosticEntry(id: UUID(), timestamp: Date(timeIntervalSince1970: 1_700_000_000), level: .info,
        source: "test", event: event, attributes: [:], error: nil, stack: [])
}

private struct DiagnosticsTestContext {
    let root: URL
    var storage: URL { root.appending(path: "saved", directoryHint: .isDirectory) }
    var configuration: NativeDiagnosticsConfiguration {
        var configuration = NativeDiagnosticsConfiguration(storageDirectory: storage, exportDirectory: root.appending(path: "exports"))
        configuration.consoleEnabled = false
        configuration.flushInterval = .seconds(3_600)
        return configuration
    }
    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "diagnostics-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
    func write(_ entries: [NativeDiagnosticEntry]) throws -> NativeDiagnosticFile {
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
        let name = "diagnostics-\(UUID().uuidString).jsonl"
        let encoder = NativeDiagnosticEntry.encoder()
        var data = Data()
        for entry in entries { data.append(try encoder.encode(entry)); data.append(0x0a) }
        try data.write(to: storage.appending(path: name))
        return NativeDiagnosticFile(id: name, createdAt: .now, byteCount: Int64(data.count), isCurrent: false)
    }
}

private final class DiagnosticConsoleCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [NativeDiagnosticEntry] = []
    func append(_ entry: NativeDiagnosticEntry) { lock.withLock { values.append(entry) } }
    var entries: [NativeDiagnosticEntry] { lock.withLock { values } }
}
