import Foundation
import XCTest
@testable import E1547

final class MarkupParserTests: XCTestCase {
    func testCanonicalCorpus() throws {
        let bundle = Bundle(for: Self.self)
        var count = 0
        for category in ["blocks", "divergences", "edge", "inline", "links", "paragraph"] {
            let url = try XCTUnwrap(bundle.url(forResource: category, withExtension: "json", subdirectory: "behavior/dtext"))
            let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
            for fixture in cases {
                let text = try XCTUnwrap(fixture["input"] as? String)
                let expected = try JSONSerialization.data(withJSONObject: try XCTUnwrap(fixture["expected"]), options: [.sortedKeys, .withoutEscapingSlashes])
                XCTAssertEqual(try DTextParser.parse(text).canonicalJSONData(), expected, "\(category): \(fixture["label"] ?? "")")
                count += 1
            }
        }
        XCTAssertEqual(count, 162, "Every frozen canonical case must execute")
    }

    func testArbitraryUnicodeAndCancellation() throws {
        let text = "Reader 日本語 🎉 " + String(repeating: "🌿comment e\u{301}\n", count: 200)
        let canonical = String(decoding: try DTextParser.parse(text).canonicalJSONData(), as: UTF8.self)
        XCTAssertTrue(canonical.contains("日本語"))
        XCTAssertTrue(canonical.contains("e\u{301}"))
        XCTAssertNil(DTextParser.parse(text, shouldCancel: { true }))
        XCTAssertTrue(DTextParser.parse("before\0after").children.isEmpty)
    }

    func testThumbnailLimitAndSuperscriptDepth() throws {
        let nodes = DTextParser.parse((1...12).map { "thumb #\($0)" }.joined(separator: " ")).children.first?.children ?? []
        let links = nodes.filter { $0.type == "link" }
        XCTAssertEqual(links.filter { $0.attributes["idType"] == "thumb" }.count, 10)
        XCTAssertEqual(links.filter { $0.attributes["idType"] == "post" }.count, 2)
        let nested = try DTextParser.parse("[sup][sub][sup][sub]value[/sub][/sup][/sub][/sup]").canonicalJSONData()
        XCTAssertTrue(String(decoding: nested, as: UTF8.self).contains("\"type\":\"fragment\""))
    }
}
