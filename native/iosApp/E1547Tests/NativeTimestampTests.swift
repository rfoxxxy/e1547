import XCTest
@testable import E1547

@MainActor final class NativeTimestampTests: XCTestCase {
    func testFractionalServerTimezoneAndUTCRepresentTheSameInstant() throws {
        let offset = try XCTUnwrap(NativeTimestamp.date("2026-08-12T18:36:06.030-04:00"))
        let utc = try XCTUnwrap(NativeTimestamp.date("2026-08-12T22:36:06.030Z"))
        XCTAssertEqual(offset, utc)
    }
    func testWholeSecondsFromAcceptedEditsRemainReadable() throws {
        let whole = try XCTUnwrap(NativeTimestamp.date("2026-10-18T02:01:26Z"))
        let fractional = try XCTUnwrap(NativeTimestamp.date("2026-10-18T02:01:26.000Z"))
        XCTAssertEqual(whole, fractional)
        XCTAssertFalse(NativeTimestamp.display("2026-10-18T02:01:26Z").contains("T02:"))
    }
    func testUnknownSourceFormatIsPreservedInsteadOfInventingADate() {
        XCTAssertNil(NativeTimestamp.date("unknown"))
        XCTAssertEqual(NativeTimestamp.display("unknown"), "unknown")
        XCTAssertEqual(NativeTimestamp.compact(""), "")
    }
}
