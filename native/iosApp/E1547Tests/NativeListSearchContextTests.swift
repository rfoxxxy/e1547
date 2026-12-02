import SwiftUI
import XCTest
@testable import E1547

@MainActor final class NativeListSearchContextTests: XCTestCase {
    func testServerDraftCommitsWithoutClosingAndCancelRestoresLatestSubmission() {
        var query = "saved", submissions: [String] = []
        let context = NativeListSearchContext(text: Binding(get: { query }, set: { query = $0 }),
            live: false, valid: { true }, onSubmit: { submissions.append(query) })
        context.begin(); context.updateQuery("first")
        XCTAssertEqual(query, "saved")
        context.commit()
        XCTAssertEqual(query, "first"); XCTAssertEqual(context.expression, "first")
        context.updateQuery("second"); context.commit()
        context.updateQuery("unsent"); context.finish()
        XCTAssertEqual(query, "second"); XCTAssertEqual(context.expression, "second")
        XCTAssertEqual(submissions, ["first", "second"])
        context.updateQuery("")
        XCTAssertEqual(query, "second", "Late deactivation cannot clear the committed source")
    }
    func testLiveDraftRollsBackOnCancelAndInvalidation() {
        var query = "saved", valid = true
        let context = NativeListSearchContext(text: Binding(get: { query }, set: { query = $0 }),
            live: true, valid: { valid }, onSubmit: {})
        context.begin(); context.updateQuery("draft")
        XCTAssertEqual(query, "draft")
        valid = false; context.finish()
        XCTAssertEqual(query, "saved")
        valid = true; context.begin(); context.updateQuery("committed"); context.commit()
        context.updateQuery("new draft"); context.finish()
        XCTAssertEqual(query, "committed")
    }
    func testInvalidatedDraftCannotOverwriteAReplacementValue() {
        var query = "saved", valid = true, submissions = 0
        let context = NativeListSearchContext(text: Binding(get: { query }, set: { query = $0 }),
            live: true, valid: { valid }, onSubmit: { submissions += 1 })
        context.begin(); context.updateQuery("draft")
        query = "external replacement"; valid = false
        context.updateQuery("old account"); context.commit(); context.finish()
        XCTAssertEqual(query, "external replacement"); XCTAssertEqual(submissions, 0)
    }
    func testReopeningStartsFromTheCurrentSourceBinding() {
        var query = "first"
        let context = NativeListSearchContext(text: Binding(get: { query }, set: { query = $0 }),
            live: false, valid: { true }, onSubmit: {})
        context.begin(); context.updateQuery("unsent"); context.finish()
        query = "externally updated"; context.begin()
        XCTAssertEqual(context.expression, query)
    }
}
