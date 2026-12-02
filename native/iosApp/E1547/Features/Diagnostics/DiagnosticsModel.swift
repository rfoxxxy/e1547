import Foundation
import Observation

struct DiagnosticExport: Identifiable { let id = UUID(); let url: URL }

@MainActor @Observable final class DiagnosticsModel {
    let diagnostics: NativeDiagnostics
    private(set) var entries: [NativeDiagnosticEntry] = []
    private(set) var visibleEntries: [NativeDiagnosticEntry] = []
    private(set) var selectedFile: NativeDiagnosticFile?
    private(set) var sourceGeneration = UUID()
    private(set) var scrollRevision = UUID()
    private(set) var loading = true
    private(set) var loadingEarlier = false
    private(set) var followingNewest = true
    private(set) var persistenceFailed = false
    private(set) var hasNewEntries = false
    private(set) var earlierOffset: UInt64 = 0
    private var endOffset: UInt64 = 0
    private var entryOffsets: [UUID: UInt64] = [:]
    private var readingRevision = UUID()
    private var latestLive: [NativeDiagnosticEntry] = []
    private var exportURL: URL?
    var query = "" { didSet { filter() } }
    var minimumLevel = NativeDiagnosticLevel.trace { didSet { filter() } }
    var selection: Set<UUID> = [] { didSet { if !selection.isEmpty { followingNewest = false } } }
    var failed = false
    var exporting = false
    var exported: DiagnosticExport?

    init(diagnostics: NativeDiagnostics) { self.diagnostics = diagnostics }

    var canLoadEarlier: Bool { selectedFile != nil && earlierOffset > 0 }
    var shareEntries: [NativeDiagnosticEntry] {
        selection.isEmpty ? visibleEntries : visibleEntries.filter { selection.contains($0.id) }
    }

    func observeLive() async {
        for await snapshot in await diagnostics.updates() {
            guard !Task.isCancelled else { return }
            accept(snapshot)
        }
    }

    func accept(_ snapshot: NativeDiagnosticSnapshot) {
        latestLive = snapshot.entries
        persistenceFailed = snapshot.persistenceFailed
        guard selectedFile == nil else { return }
        loading = false
        if followingNewest {
            entries = latestLive; hasNewEntries = false; filter()
        } else { hasNewEntries = latestLive.last?.id != entries.last?.id }
    }

    func select(_ file: NativeDiagnosticFile?) {
        selectedFile = file; sourceGeneration = UUID(); readingRevision = UUID(); selection.removeAll()
        followingNewest = true; hasNewEntries = false; failed = false
        loadingEarlier = false
        earlierOffset = 0; endOffset = 0; entryOffsets.removeAll()
        entries = file == nil ? latestLive : []; loading = file != nil
        filter(); scrollRevision = UUID()
    }

    func observeSaved() async {
        guard let file = selectedFile else { return }
        let generation = sourceGeneration
        do {
            let initialRevision = readingRevision
            let page = try await diagnostics.readTail(file)
            try Task.checkCancellation()
            guard generation == sourceGeneration else { return }
            if initialRevision == readingRevision { replace(page); scrollRevision = UUID() }
            loading = false
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(2))
                guard generation == sourceGeneration else { return }
                guard followingNewest else { continue }
                let revision = readingRevision
                let page = try await diagnostics.readNext(file, after: endOffset)
                try Task.checkCancellation()
                guard generation == sourceGeneration else { return }
                // A user may start scrolling while this actor read is in flight.
                guard followingNewest, revision == readingRevision else { continue }
                if page.endOffset < endOffset { replace(page) }
                else { append(page) }
            }
        } catch is CancellationError { }
        catch { if generation == sourceGeneration { loading = false; failed = true } }
    }

    func pauseFollowing() { followingNewest = false }

    func showNewest() async {
        let generation = sourceGeneration
        let revision = UUID(); readingRevision = revision; loadingEarlier = false
        selection.removeAll()
        if let selectedFile {
            do {
                let page = try await diagnostics.readTail(selectedFile)
                guard generation == sourceGeneration, revision == readingRevision else { return }
                replace(page)
            } catch { failed = true; return }
        } else { entries = latestLive; filter() }
        followingNewest = true; hasNewEntries = false; scrollRevision = UUID()
    }

    func loadEarlier() async {
        guard let file = selectedFile, canLoadEarlier, !loadingEarlier else { return }
        followingNewest = false; loadingEarlier = true
        let generation = sourceGeneration
        let revision = UUID(); readingRevision = revision
        defer { if generation == sourceGeneration, revision == readingRevision { loadingEarlier = false } }
        do {
            let page = try await diagnostics.readEarlier(file, before: earlierOffset)
            guard generation == sourceGeneration, revision == readingRevision else { return }
            let known = Set(entries.map(\.id))
            entries.insert(contentsOf: page.entries.filter { !known.contains($0.id) }, at: 0)
            entryOffsets.merge(page.entryOffsets) { old, _ in old }
            earlierOffset = page.startOffset
            filter()
        } catch { if generation == sourceGeneration { failed = true } }
    }

    func export() async {
        guard !exporting, !shareEntries.isEmpty else { return }
        let snapshot = shareEntries
        exporting = true
        defer { exporting = false }
        do {
            let url = try await diagnostics.export(snapshot)
            exportURL = url; exported = DiagnosticExport(url: url)
        }
        catch { failed = true }
    }

    func finishExport() {
        guard let url = exportURL else { return }
        exportURL = nil; exported = nil
        Task { await diagnostics.removeExport(url) }
    }

    private func replace(_ page: NativeDiagnosticPage) {
        entries = Array(page.entries.suffix(NativeDiagnostics.savedTailLimit))
        entryOffsets = page.entryOffsets
        earlierOffset = entries.first.flatMap { entryOffsets[$0.id] } ?? page.startOffset
        endOffset = page.endOffset
        filter()
    }

    private func append(_ page: NativeDiagnosticPage) {
        guard page.endOffset > endOffset else { return }
        let known = Set(entries.map(\.id))
        entries.append(contentsOf: page.entries.filter { !known.contains($0.id) })
        entryOffsets.merge(page.entryOffsets) { old, _ in old }
        if entries.count > NativeDiagnostics.savedTailLimit {
            let removed = entries.prefix(entries.count - NativeDiagnostics.savedTailLimit)
            for entry in removed { entryOffsets[entry.id] = nil }
            entries.removeFirst(entries.count - NativeDiagnostics.savedTailLimit)
            earlierOffset = entries.first.flatMap { entryOffsets[$0.id] } ?? page.startOffset
        }
        endOffset = page.endOffset
        filter()
    }

    private func filter() {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        visibleEntries = entries.filter { $0.level >= minimumLevel && (search.isEmpty || $0.text.localizedStandardContains(search)) }
        selection.formIntersection(Set(visibleEntries.map(\.id)))
    }
}
