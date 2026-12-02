#if DEBUG
import XCTest
@testable import E1547

@MainActor final class TestHostIsolationTests: XCTestCase {
    func testSchemeLaunchesAnIsolatedHostWithoutResumingNormalAppTasks() throws {
        let fixture = try XCTUnwrap(DebugUIFixture.active, "Unit tests must use the scheme's explicit fixture launch arguments")
        XCTAssertFalse(AppServices.shared.backgroundEnabled)
        let store = try AppServices.shared.store()
        XCTAssertEqual(store.active?.id, fixture.identityID)
        XCTAssertEqual(store.active?.host, "http://127.0.0.1:18087")
        XCTAssertEqual(store.taskFileStorage.root.standardizedFileURL,
                       fixture.directory.appending(path: "QueuedOriginals", directoryHint: .isDirectory).standardizedFileURL)
        XCTAssertNotEqual(store.taskFileStorage.root.standardizedFileURL, TaskFileStorage().root.standardizedFileURL)
        XCTAssertTrue(try store.tasks.repository.all(identityID: fixture.identityID).isEmpty)
    }
}
#endif
