import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import E1547

@MainActor final class HistoryPreviewTests: XCTestCase {
    func testLargeUnicodeEntryKeepsOnlyBoundedRowsAndLoadsExactOwnedDescription() throws {
        let fixture = try HistoryPreviewFixture()
        let text = String(repeating: "日本語🐾e\u{301}\n", count: 160_000) + "END-OF-FULL-DESCRIPTION"
        XCTAssertGreaterThan(text.utf8.count, 2 * 1024 * 1024)
        let request = HistoryRequest(link: "/posts/1000", category: .items, type: .posts, title: "Large entry", subtitle: text,
                                     thumbnails: ["preview-one", "preview-two"], thumbnailPostIDs: [1000, 1021])
        XCTAssertTrue(try fixture.history.add(request, identityID: fixture.owner.id))
        let item = try XCTUnwrap(fixture.history.page(identityID: fixture.owner.id, page: 1).first)
        XCTAssertTrue(item.previewLoaded); XCTAssertTrue(item.hasDescription)
        XCTAssertLessThanOrEqual(try XCTUnwrap(item.request.subtitle).unicodeScalars.count, HistoryPreview.textBudget + 1)
        XCTAssertLessThanOrEqual(try XCTUnwrap(item.request.subtitle).utf8.count, (HistoryPreview.textBudget + 1) * 4)
        XCTAssertFalse(item.request.subtitle?.contains("END-OF-FULL-DESCRIPTION") == true)
        let full = try XCTUnwrap(fixture.history.description(id: item.id, identityID: fixture.owner.id))
        XCTAssertTrue(full.text == text)
        XCTAssertNil(try fixture.history.description(id: item.id, identityID: fixture.other.id))
        XCTAssertNil(try fixture.history.link(id: item.id, identityID: fixture.other.id))
        let exported = try XCTUnwrap(NativeBackupService.snapshot(store: fixture.store).history.first)
        XCTAssertTrue(exported.subtitle == text, "Backup reads the original record, not the row projection")
    }

    func testOneHugeGraphemeAndCollapsedMarkupCannotExpandOrLeakRowPreview() {
        let giantGrapheme = "e" + String(repeating: "\u{301}", count: 1_100_000)
        XCTAssertGreaterThan(giantGrapheme.utf8.count, 2 * 1024 * 1024)
        let value = HistoryPreview(request: .init(link: "/posts/1", category: .items, type: .posts, subtitle: giantGrapheme))
        XCTAssertTrue(value.bounded)
        XCTAssertLessThanOrEqual(value.subtitle?.unicodeScalars.count ?? 0, HistoryPreview.textBudget + 1)
        for body in ["Before [spoiler]CONCEALED" + giantGrapheme, "[section=Hidden]CONCEALED\n" + giantGrapheme] {
            let preview = HistoryPreview(request: .init(link: "/posts/1", category: .items, type: .posts, subtitle: body))
            XCTAssertFalse(preview.subtitle?.contains("CONCEALED") == true)
            XCTAssertTrue(preview.hasDescription)
        }
        let controller = UIHostingController(rootView: HistoryRowDescription(text: String(repeating: "Visible paragraph\n\n", count: 100)))
        // Explicit three-line text includes the font's interline leading;
        // multiplying one line's bounding box does not.
        let threeLines = UIHostingController(rootView: Text(verbatim: "Visible paragraph\n\nVisible paragraph").font(.subheadline))
        let proposal = CGSize(width: 280, height: 100_000)
        let threeLineHeight = threeLines.sizeThatFits(in: proposal).height
        let height = controller.sizeThatFits(in: proposal).height
        XCTAssertGreaterThan(threeLineHeight, 0)
        XCTAssertEqual(height, threeLineHeight)
    }

    func testLegacyPageDoesNotHydrateWholeBodiesAndOnlyRequestedPreviewIsCached() throws {
        let fixture = try HistoryPreviewFixture(), context = ModelContext(fixture.store.persistence)
        let large = String(repeating: "深いUnicode🐾\n", count: 150_000)
        XCTAssertGreaterThan(large.utf8.count, 2 * 1024 * 1024)
        for index in 0..<6 {
            context.insert(HistoryRecord(identityID: fixture.owner.id, request: .init(link: "/posts/\(index + 1)", category: .items, type: .posts,
                title: "Legacy \(index)", subtitle: large + String(index))))
        }
        try context.save()
        let page = try fixture.history.page(identityID: fixture.owner.id, page: 1)
        XCTAssertEqual(page.count, 6)
        XCTAssertTrue(page.allSatisfy { !$0.previewLoaded && $0.request.subtitle == nil && $0.request.title == nil })
        XCTAssertEqual(try fixture.cacheCount(), 0)
        let item = try XCTUnwrap(page.first)
        let preview = try XCTUnwrap(fixture.history.preview(id: item.id, identityID: fixture.owner.id))
        XCTAssertTrue(preview.bounded); XCTAssertEqual(try fixture.cacheCount(), 1)
        let again = try fixture.history.page(identityID: fixture.owner.id, page: 1)
        XCTAssertEqual(again.filter(\.previewLoaded).count, 1)
        XCTAssertEqual(again.filter { !$0.previewLoaded }.count, 5)
        XCTAssertNotNil(try fixture.history.description(id: item.id, identityID: fixture.owner.id)?.text)
    }

    func testDeepDescriptionFilterRemainsSeparateFromTitleLinkDateAndKindBeforePaging() throws {
        try withDiskFixture { fixture in
            let now = Date.now
            let large = String(repeating: "日本語🐾", count: 220_000)
            XCTAssertGreaterThan(large.utf8.count, 2 * 1024 * 1024)
            let day = Calendar.current.startOfDay(for: now).addingTimeInterval(12 * 3600)
            let records: [HistoryRequest] = [
                .init(visitedAt: day, link: "/posts/10", category: .items, type: .posts, title: "CÁT 1", subtitle: large + " TAILTOKEN"),
                .init(visitedAt: day.addingTimeInterval(1), link: "/posts/11", category: .items, type: .posts, title: "CÁT 2", subtitle: large + " TAILTOKEN"),
                .init(visitedAt: day.addingTimeInterval(2), link: "/posts/12", category: .items, type: .posts, title: "cat TAILTOKEN", subtitle: large),
                .init(visitedAt: day.addingTimeInterval(3), link: "/posts/13", category: .searches, type: .posts, title: "cat search", subtitle: large + " TAILTOKEN"),
                .init(visitedAt: day.addingTimeInterval(4), link: "/posts/14", category: .items, type: .topics, title: "cat topic", subtitle: large + " TAILTOKEN"),
                .init(visitedAt: day.addingTimeInterval(-86400), link: "/posts/15", category: .items, type: .posts, title: "cat yesterday", subtitle: large + " TAILTOKEN"),
            ]
            for request in records { try fixture.history.add(request, identityID: fixture.owner.id, now: request.visitedAt) }
            try fixture.history.add(records[0], identityID: fixture.other.id, now: day)
            let filter = HistoryFilter(day: day, title: "cat", subtitle: "tailtoken", link: "/posts", categories: [.items], types: [.posts])
            XCTAssertEqual(try fixture.history.page(identityID: fixture.owner.id, page: 1, size: 1, filter: filter).map(\.request.title), ["CÁT 2"])
            XCTAssertEqual(try fixture.history.page(identityID: fixture.owner.id, page: 2, size: 1, filter: filter).map(\.request.title), ["CÁT 1"])
            XCTAssertTrue(try fixture.history.page(identityID: fixture.owner.id, page: 3, size: 1, filter: filter).isEmpty)
        }
    }

    func testExactThreeMinuteDuplicateUsesFullTextAndOrderedThumbnails() throws {
        try withDiskFixture { fixture in
            let now = Date.now
            let body = String(repeating: "文🐾", count: 320_000)
            XCTAssertGreaterThan(body.utf8.count, 2 * 1024 * 1024)
            var request = HistoryRequest(visitedAt: now, link: "/posts/1", category: .items, type: .posts, title: "Same", subtitle: body + "A", thumbnails: ["a", "b"])
            XCTAssertTrue(try fixture.history.add(request, identityID: fixture.owner.id, now: now))
            request.visitedAt = now.addingTimeInterval(179)
            XCTAssertFalse(try fixture.history.add(request, identityID: fixture.owner.id, now: request.visitedAt))
            XCTAssertEqual(try fixture.history.page(identityID: fixture.owner.id, page: 1).first?.request.visitedAt, now)
            request.subtitle = body + "B"
            XCTAssertTrue(try fixture.history.add(request, identityID: fixture.owner.id, now: request.visitedAt), "An identical preview does not imply duplicate full text")
            request.subtitle = body + "A"; request.visitedAt = now.addingTimeInterval(180)
            XCTAssertTrue(try fixture.history.add(request, identityID: fixture.owner.id, now: request.visitedAt))
            request.thumbnails.reverse()
            XCTAssertTrue(try fixture.history.add(request, identityID: fixture.owner.id, now: request.visitedAt))
            XCTAssertTrue(try fixture.history.add(request, identityID: fixture.other.id, now: request.visitedAt))
        }
    }

    func testDeletionAndRetentionRemoveDerivedCacheWithoutTouchingOtherOwner() throws {
        let fixture = try HistoryPreviewFixture(), now = Date.now
        try fixture.history.add(.init(visitedAt: now, link: "/posts/1", category: .items, type: .posts, subtitle: "First"), identityID: fixture.owner.id)
        try fixture.history.add(.init(visitedAt: now, link: "/posts/2", category: .items, type: .posts, subtitle: "Other owner"), identityID: fixture.other.id)
        let first = try XCTUnwrap(fixture.history.page(identityID: fixture.owner.id, page: 1).first)
        try fixture.history.remove(ids: [first.id], identityID: fixture.owner.id)
        XCTAssertNil(try fixture.history.description(id: first.id, identityID: fixture.owner.id))
        XCTAssertEqual(try fixture.cacheCount(), 1)
        try fixture.history.add(.init(visitedAt: now.addingTimeInterval(-90 * 86400), link: "/posts/3", category: .items, type: .posts, subtitle: "Old"), identityID: fixture.owner.id)
        try fixture.history.trim(identityID: fixture.owner.id, now: now)
        XCTAssertEqual(try fixture.cacheCount(), 1)
        XCTAssertEqual(try fixture.history.page(identityID: fixture.other.id, page: 1).count, 1)
    }
    private func withDiskFixture(_ body: (HistoryPreviewFixture) throws -> Void) throws {
        let directory = URL.temporaryDirectory.appending(path: "history-preview-disk-tests-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        // Release the entire SwiftData context/container graph before unlinking
        // SQLite's store, WAL, and shared-memory files.
        try autoreleasepool { try body(HistoryPreviewFixture(onDisk: true, directory: directory)) }
    }
}

@MainActor private final class HistoryPreviewFixture {
    let suite = "history-preview.tests." + UUID().uuidString
    let directory: URL
    private let removesDirectoryOnDeinit: Bool
    let store: IdentityStore
    let history: HistoryRepository
    let owner: Identity
    let other: Identity
    init(onDisk: Bool = false, directory: URL? = nil) throws {
        self.directory = directory ?? URL.temporaryDirectory.appending(path: "history-preview-tests-" + UUID().uuidString, directoryHint: .isDirectory)
        removesDirectoryOnDeinit = directory == nil
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        let schema = Schema(versionedSchema: NativeSchemaV8.self)
        let configuration = onDisk
            ? ModelConfiguration(schema: schema, url: self.directory.appending(path: "history.store"))
            : ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, migrationPlan: NativeMigrationPlan.self, configurations: configuration)
        store = try IdentityStore(container: container, vault: HistoryPreviewVault(), defaults: UserDefaults(suiteName: suite)!,
                                  taskFiles: TaskFileStorage(root: self.directory.appending(path: "QueuedOriginals", directoryHint: .isDirectory)))
        owner = try XCTUnwrap(store.active)
        other = try store.save(id: nil, host: "https://other.example", username: nil, secrets: IdentitySecrets())
        history = HistoryRepository(store: store)
    }
    func cacheCount() throws -> Int {
        let namespace = HistoryPreview.namespace
        return try ModelContext(store.persistence).fetchCount(FetchDescriptor<AccountCacheRecord>(predicate: #Predicate { $0.namespace == namespace }))
    }
    deinit {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        if removesDirectoryOnDeinit { try? FileManager.default.removeItem(at: directory) }
    }
}
@MainActor private final class HistoryPreviewVault: SecretStorage {
    private var values: [UUID: IdentitySecrets] = [:]
    func read(_ identityID: UUID) throws -> IdentitySecrets? { values[identityID] }
    func write(_ secrets: IdentitySecrets, for identityID: UUID) throws { values[identityID] = secrets }
    func remove(_ identityID: UUID) throws { values[identityID] = nil }
}
