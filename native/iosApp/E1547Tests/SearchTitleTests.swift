import XCTest
@testable import E1547

/// Reference `_PostPageTitle` (7021670f), as the Android port pins it.
@MainActor final class SearchTitleTests: XCTestCase {
    func testASearchForOneUploaderIsTitledAsTheirUploads() {
        XCTAssertEqual(SearchTitle.of("user:me", username: "me"), .uploads(nil))
        XCTAssertEqual(SearchTitle.of("user:Me", username: "me"), .uploads(nil), "The signed-in name matches regardless of case")
        XCTAssertEqual(SearchTitle.of("user:some_artist", username: "me"), .uploads("some_artist"))
        XCTAssertEqual(SearchTitle.of("  user:some_artist ", username: nil), .uploads("some_artist"), "A guest has no own uploads")
        XCTAssertEqual(SearchTitle.of("user:some_artist", username: ""), .uploads("some_artist"))
    }

    func testAnyTopLevelUserTermTitlesTheSearchAsInTheReference() {
        XCTAssertEqual(SearchTitle.of("user:me cat", username: "me"), .uploads(nil))
        XCTAssertEqual(SearchTitle.of("rating:s user:foo", username: "me"), .uploads("foo"))
        XCTAssertEqual(SearchTitle.of("user:foo user:bar", username: "me"), .uploads("foo"), "The first user term names the uploader")
        XCTAssertEqual(SearchTitle.of("user: user:foo", username: "me"), .uploads("foo"), "An empty user term is no user term")
        XCTAssertEqual(SearchTitle.of("user:!42", username: "me"), .uploads("!42"), "The reference shows an id lookup's value as the name")
    }

    func testAnyOtherSearchKeepsTheRouteTitle() {
        XCTAssertNil(SearchTitle.of("", username: "me"))
        XCTAssertNil(SearchTitle.of("cat", username: "me"))
        XCTAssertNil(SearchTitle.of("-user:me", username: "me"))
        XCTAssertNil(SearchTitle.of("~user:me", username: "me"))
        XCTAssertNil(SearchTitle.of("( user:me ) cat", username: "me"), "A grouped term is not top-level")
        XCTAssertNil(SearchTitle.of("user:", username: "me"))
        XCTAssertNil(SearchTitle.of("fav:me", username: "me"))
        XCTAssertNil(SearchTitle.of("user:foo fav:me", username: "me"), "Favorites take precedence in the reference")
        XCTAssertNil(SearchTitle.of("order:rank user:foo", username: "me"), "Hot takes precedence in the reference")
    }
}
