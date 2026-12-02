import Foundation
import Kingfisher
import XCTest
@testable import E1547

@MainActor final class CacheStorageTests: XCTestCase {
    func testItemRemovalFailurePreservesActiveBackendForRetryAndRefill() async throws {
        let root = try temporaryStorageDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FailingCacheFileManager()
        let backend = try DiskStorage.Backend<Data>(config: .init(name: "identity." + UUID().uuidString, sizeLimit: 0, fileManager: files, directory: root))
        try backend.store(value: Data(repeating: 1, count: 37), forKey: "image")
        files.cacheDirectory = backend.directoryURL
        // Recreating the active directory would fail and permanently poison
        // this same backend. Entry-only cleanup must never need to recreate it.
        files.denyDirectoryCreation = true
        let inode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: backend.directoryURL.path)[.systemFileNumber] as? NSNumber)
        let inventory = AppImageCache(root: root, disk: .fileSystem(fileManager: { files }))
        await inventory.clear()
        XCTAssertTrue(inventory.clearFailed)
        XCTAssertFalse(inventory.measurementFailed)
        XCTAssertEqual(inventory.diskBytes, 37)
        XCTAssertEqual(try backend.value(forKey: "image"), Data(repeating: 1, count: 37))
        await inventory.measure()
        XCTAssertTrue(inventory.clearFailed, "A successful size measurement cannot erase a clear failure")
        files.denyRemoval = false
        await inventory.clear()
        XCTAssertFalse(inventory.failed)
        XCTAssertEqual(inventory.diskBytes, 0)
        XCTAssertEqual(files.directoryRemovalAttempts, 0)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: backend.directoryURL.path)[.systemFileNumber] as? NSNumber, inode)
        XCTAssertNil(try backend.value(forKey: "image"), "The cached filename index must allow removed files to become misses")
        try backend.store(value: Data(repeating: 2, count: 19), forKey: "image")
        try backend.store(value: Data(repeating: 3, count: 23), forKey: "refilled", forcedExtension: "png")
        XCTAssertEqual(try backend.value(forKey: "image"), Data(repeating: 2, count: 19))
        XCTAssertEqual(try backend.value(forKey: "refilled", forcedExtension: "png"), Data(repeating: 3, count: 23))
        await inventory.measure()
        XCTAssertEqual(inventory.diskBytes, 42)
        XCTAssertFalse(inventory.failed)
    }

    func testInventoryPreservesDurableFilesUnownedCachesAndSymlinkTargets() async throws {
        let root = try temporaryStorageDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let owned = cacheDirectory(in: root), removed = cacheDirectory(in: root)
        for directory in [owned.appendingPathComponent("nested"), removed] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(repeating: 3, count: 23).write(to: directory.appendingPathComponent("image"))
        }
        let durable = ["downloads/original", "default.store", "default.store-wal", "default.store-shm", "diagnostics/events", "com.onevcat.Kingfisher.ImageCache.identity.not-a-uuid/image"]
        for path in durable {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 4, count: 31).write(to: file)
        }
        try FileManager.default.createSymbolicLink(at: owned.appendingPathComponent("linked-originals"), withDestinationURL: root.appendingPathComponent("downloads"))
        let linkedCache = cacheDirectory(in: root)
        try FileManager.default.createSymbolicLink(at: linkedCache, withDestinationURL: root.appendingPathComponent("downloads"))
        let inventory = AppImageCache(root: root)
        await inventory.measure()
        XCTAssertEqual(inventory.diskBytes, 46)
        await inventory.clear()
        XCTAssertFalse(inventory.failed)
        XCTAssertEqual(inventory.diskBytes, 0)
        for path in durable { XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(path)).count, 31, path) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: linkedCache.path))
    }

    func testMeasurementErrorMakesSizeUnavailableAndRetryRecovers() async {
        let failure = LockedStorageValue(true)
        let inventory = AppImageCache(disk: .init(measure: { _ in
            if failure.value { throw CocoaError(.fileReadNoPermission) }
            return 71
        }, clear: { _ in }))
        await inventory.measure()
        XCTAssertNil(inventory.diskBytes)
        XCTAssertTrue(inventory.measurementFailed)
        XCTAssertFalse(inventory.isBusy)
        failure.value = false
        await inventory.measure()
        XCTAssertEqual(inventory.diskBytes, 71)
        XCTAssertFalse(inventory.failed)
    }

    func testClearReportsMeasuredRemainderAndRefillInsteadOfAssumingZero() async {
        let inventory = AppImageCache(disk: .init(measure: { _ in 83 }, clear: { _ in }))
        await inventory.clear()
        XCTAssertEqual(inventory.diskBytes, 83)
        XCTAssertFalse(inventory.failed)
    }

    func testMeasurementBlocksClearAndCancellationDoesNotPublishStaleSize() async throws {
        let gate = StorageOperationGate(), clearCalls = LockedStorageValue(0)
        let inventory = AppImageCache(disk: .init(measure: { _ in
            try gate.block()
            return 101
        }, clear: { _ in clearCalls.value += 1 }))
        let measurement = Task { await inventory.measure() }
        defer { gate.release() }
        try await waitForStorageOperation(gate)
        XCTAssertTrue(inventory.isMeasuring)
        await inventory.clear()
        await inventory.measure()
        XCTAssertEqual(clearCalls.value, 0)
        measurement.cancel()
        gate.release()
        await measurement.value
        XCTAssertNil(inventory.diskBytes)
        XCTAssertFalse(inventory.isBusy)
        XCTAssertFalse(inventory.failed)
        await inventory.measure()
        XCTAssertEqual(inventory.diskBytes, 101)
    }

    func testRepeatedClearIsBlockedAndCancelledPartialClearStillMeasuresRemainder() async throws {
        let gate = StorageOperationGate(), clearCalls = LockedStorageValue(0), measureCalls = LockedStorageValue(0)
        let inventory = AppImageCache(disk: .init(measure: { _ in
            measureCalls.value += 1
            return 47
        }, clear: { _ in
            clearCalls.value += 1
            try gate.block()
        }))
        let clearing = Task { await inventory.clear() }
        defer { gate.release() }
        try await waitForStorageOperation(gate)
        XCTAssertTrue(inventory.isClearing)
        await inventory.clear()
        await inventory.measure()
        XCTAssertEqual(clearCalls.value, 1)
        XCTAssertEqual(measureCalls.value, 0)
        clearing.cancel()
        gate.release()
        await clearing.value
        XCTAssertTrue(inventory.clearFailed)
        XCTAssertFalse(inventory.measurementFailed)
        XCTAssertEqual(inventory.diskBytes, 47)
        XCTAssertEqual(measureCalls.value, 1)
        XCTAssertFalse(inventory.isBusy)
    }

    private func cacheDirectory(in root: URL) -> URL {
        root.appendingPathComponent("com.onevcat.Kingfisher.ImageCache.identity." + UUID().uuidString)
    }
}

@MainActor final class DatabaseSizeTests: XCTestCase {
    func testMissingSidecarsAreOptionalAndDuplicateConfigurationsCountOnce() throws {
        let root = try temporaryStorageDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let database = root.appendingPathComponent("default.store")
        try Data(repeating: 1, count: 101).write(to: database)
        XCTAssertEqual(try DatabaseSizeMeasurement.totalBytes(storeURLs: [database, database]), 101)
        try Data(repeating: 2, count: 29).write(to: URL(fileURLWithPath: database.path + "-wal"))
        try Data(repeating: 3, count: 17).write(to: URL(fileURLWithPath: database.path + "-shm"))
        let alias = root.appendingPathComponent("alias.store")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: database)
        XCTAssertEqual(try DatabaseSizeMeasurement.totalBytes(storeURLs: [database, database, alias]), 147)
        XCTAssertEqual(try DatabaseSizeMeasurement.totalBytes(storeURLs: [alias]), 147)
    }

    func testMissingMainStoreIsUnavailableAndRetryMeasuresCreatedStore() async throws {
        let root = try temporaryStorageDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let database = root.appendingPathComponent("default.store"), model = DatabaseSizeModel()
        await model.measure(storeURLs: [database])
        XCTAssertEqual(model.state, .unavailable)
        try Data(repeating: 1, count: 89).write(to: database)
        await model.measure(storeURLs: [database])
        XCTAssertEqual(model.state, .measured(89))
    }

    func testSidecarPermissionErrorIsNotTreatedAsMissingOrZero() async {
        let database = URL(fileURLWithPath: "/storage/default.store")
        let model = DatabaseSizeModel { urls in
            try DatabaseSizeMeasurement.totalBytes(storeURLs: urls) { url in
                if url.path.hasSuffix("-wal") { throw CocoaError(.fileReadNoPermission) }
                if url.path.hasSuffix("-shm") { throw CocoaError(.fileReadNoSuchFile) }
                return 123
            }
        }
        await model.measure(storeURLs: [database])
        XCTAssertEqual(model.state, .unavailable)
    }

    func testMainStorePermissionFailureAndConfiguredSidecarRemainRequired() throws {
        let database = URL(fileURLWithPath: "/storage/default.store")
        XCTAssertThrowsError(try DatabaseSizeMeasurement.totalBytes(storeURLs: [database]) { _ in throw CocoaError(.fileReadNoPermission) })
        let otherMainStore = URL(fileURLWithPath: database.path + "-wal")
        XCTAssertThrowsError(try DatabaseSizeMeasurement.totalBytes(storeURLs: [database, otherMainStore]) { url in
            if url == database { return 123 }
            throw CocoaError(.fileReadNoSuchFile)
        })
    }

    func testNewMeasurementFencesLateResultAndCancellationLeavesRetryableUnavailableState() async throws {
        let gate = StorageOperationGate()
        let old = URL(fileURLWithPath: "/old.store"), current = URL(fileURLWithPath: "/current.store")
        let model = DatabaseSizeModel { urls in
            if urls == [old] { try gate.block(); return 11 }
            return 22
        }
        let previous = Task { await model.measure(storeURLs: [old]) }
        defer { gate.release() }
        try await waitForStorageOperation(gate)
        XCTAssertEqual(model.state, .calculating)
        await model.measure(storeURLs: [current])
        gate.release()
        await previous.value
        XCTAssertEqual(model.state, .measured(22))

        let cancelGate = StorageOperationGate()
        let cancellable = DatabaseSizeModel { _ in try cancelGate.block(); return 33 }
        let cancelled = Task { await cancellable.measure(storeURLs: [old]) }
        defer { cancelGate.release() }
        try await waitForStorageOperation(cancelGate)
        cancelled.cancel()
        cancelGate.release()
        await cancelled.value
        XCTAssertEqual(cancellable.state, .unavailable)
        await cancellable.measure(storeURLs: [current])
        XCTAssertEqual(cancellable.state, .measured(33))
    }
}

private func temporaryStorageDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("storage-tests-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private final class LockedStorageValue<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

private final class FailingCacheFileManager: FileManager, @unchecked Sendable {
    private let failure = LockedStorageValue(true)
    private let recreationFailure = LockedStorageValue(false)
    private let directory = LockedStorageValue<URL?>(nil)
    private let removals = LockedStorageValue(0)
    var cacheDirectory: URL? {
        get { directory.value }
        set { directory.value = newValue }
    }
    var denyDirectoryCreation: Bool {
        get { recreationFailure.value }
        set { recreationFailure.value = newValue }
    }
    var directoryRemovalAttempts: Int { removals.value }
    var denyRemoval: Bool {
        get { failure.value }
        set { failure.value = newValue }
    }
    override func removeItem(at URL: URL) throws {
        if URL.standardizedFileURL == cacheDirectory?.standardizedFileURL {
            removals.value += 1
        } else if denyRemoval {
            throw CocoaError(.fileWriteNoPermission)
        }
        try super.removeItem(at: URL)
    }
    override func createDirectory(atPath path: String, withIntermediateDirectories createIntermediates: Bool, attributes: [FileAttributeKey: Any]? = nil) throws {
        if denyDirectoryCreation { throw CocoaError(.fileWriteNoPermission) }
        try super.createDirectory(atPath: path, withIntermediateDirectories: createIntermediates, attributes: attributes)
    }
}

private final class StorageOperationGate: @unchecked Sendable {
    private let condition = NSCondition()
    private var started = false
    private var released = false
    var hasStarted: Bool { condition.withLock { started } }
    func block() throws {
        condition.lock()
        started = true
        let deadline = Date().addingTimeInterval(5)
        while !released {
            if !condition.wait(until: deadline) {
                condition.unlock()
                throw CocoaError(.fileReadUnknown)
            }
        }
        condition.unlock()
        try Task.checkCancellation()
    }
    func release() {
        condition.withLock { released = true; condition.broadcast() }
    }
}

@MainActor private func waitForStorageOperation(_ gate: StorageOperationGate) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !gate.hasStarted, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
    XCTAssertTrue(gate.hasStarted, "The worker must start before the concurrent operation is tested")
}
