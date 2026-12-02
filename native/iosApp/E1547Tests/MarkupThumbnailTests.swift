import XCTest
@testable import E1547

final class MarkupThumbnailTests: XCTestCase {
    func testOnlyVisibleThumbnailReferencesReachCaller() throws {
        let paragraph = try XCTUnwrap(DTextParser.parse("thumb #41 post #42 [spoiler]thumb #43[/spoiler]").children.first)
        let hidden = DTextThumbnailReferences.visible(in: paragraph.children, path: "root/0", revealed: [])
        XCTAssertEqual(hidden, [DTextThumbnailReference(id: "41", href: "/posts/41")])
        let shown = DTextThumbnailReferences.visible(in: paragraph.children, path: "root/0", revealed: ["/root/0/inline4"])
        XCTAssertEqual(shown.map(\.id), ["41", "43"])
    }
    func testReferenceCapAndArbitraryLargeIdArePreserved() throws {
        let paragraph = try XCTUnwrap(DTextParser.parse((1...12).map { "thumb #\($0)" }.joined(separator: " ")).children.first)
        XCTAssertEqual(DTextThumbnailReferences.visible(in: paragraph.children, path: "root/0", revealed: []).count, 10)
        let large = try XCTUnwrap(DTextParser.parse("thumb #9999999999999999999999999").children.first)
        XCTAssertEqual(DTextThumbnailReferences.visible(in: large.children, path: "root/0", revealed: []).first?.id, "9999999999999999999999999")
    }
}
