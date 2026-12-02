import XCTest
@testable import E1547

final class BlacklistSearchTests: XCTestCase {
    func testRangeEditorKeepsSignedAndLargeValuesAndRejectsInvalidBounds() {
        XCTAssertEqual(SearchNumberRange(raw: "-20..2000").expression, "-20..2000")
        XCTAssertEqual(SearchNumberRange(raw: "..-3").expression, "<=-3")
        XCTAssertEqual(SearchNumberRange(raw: ">20").expression, ">=21")
        XCTAssertEqual(SearchNumberRange(raw: "=<1000").expression, "<=1000")
        XCTAssertNil(SearchNumberRange(mode: .between, first: "20", second: "3").expression)
        XCTAssertNil(SearchNumberRange(mode: .exact, first: "bad", second: "").expression)
        let query = SearchExpression(raw: "cat ~dog score:>=20 rating:s # keep this")
        XCTAssertEqual(query.setting("score", to: "-20..2000").raw, "cat ~dog score:-20..2000 rating:s # keep this")
    }

    func testAllExportedReferenceBlacklistCases() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "blacklist", withExtension: "json", subdirectory: "behavior"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 87)
        for item in cases {
            let id = item["id"] as? String ?? ""
            let input = try XCTUnwrap(item["input"] as? [String: Any])
            let raw = try XCTUnwrap(input["post"] as? [String: Any])
            let rules = try XCTUnwrap(input["rules"] as? [String])
            var post = Post(id: (raw["id"] as? NSNumber)?.int64Value ?? 0, previewURL: nil, fileURL: nil, mediaVariants: [])
            post.tags = raw["tags"] as? [String: [String]] ?? [:]
            post.score = (raw["score"] as? NSNumber)?.intValue ?? 0
            post.favoriteCount = (raw["favCount"] as? NSNumber)?.intValue ?? 0
            post.favorited = raw["isFavorited"] as? Bool ?? false
            post.rating = raw["rating"] as? String ?? "s"
            post.fileExtension = raw["ext"] as? String ?? ""
            post.width = (raw["width"] as? NSNumber)?.intValue ?? 0
            post.height = (raw["height"] as? NSNumber)?.intValue ?? 0
            post.fileSize = (raw["size"] as? NSNumber)?.int64Value ?? 0
            post.uploaderID = (raw["uploaderId"] as? NSNumber)?.int64Value ?? 0
            post.uploaderName = raw["uploaderName"] as? String
            post.poolIDs = (raw["pools"] as? [NSNumber])?.map(\.int64Value) ?? []
            post.isDeleted = raw["isDeleted"] as? Bool ?? false
            let actual = BlacklistMatcher.deniers(for: post, rules: rules)
            if item["operation"] as? String == "getDeniers" {
                XCTAssertEqual(actual, item["expected"] as? [String], id)
            } else { XCTAssertEqual(!actual.isEmpty, item["expected"] as? Bool, id) }
        }
    }

    func testStructuredFilterPreservesGroupsQuotesNegationAlternativesAndComment() {
        let query = SearchExpression(raw: "cat -( dog ~bird ) source:\"a b\\\" c\" score:>10 # comment")
        let updated = query.setting("score", to: ">=20")
        XCTAssertEqual(updated.raw, "cat -( dog ~bird ) source:\"a b\\\" c\" score:>=20 # comment")
        XCTAssertEqual(updated.setting("rating", to: "s").raw, "cat -( dog ~bird ) source:\"a b\\\" c\" score:>=20 rating:s # comment")
        XCTAssertEqual(updated.setting("score", to: "").raw, "cat -( dog ~bird ) source:\"a b\\\" c\" # comment")
        XCTAssertEqual(updated.value(for: "source"), "a b\" c")
    }

    func testAutocompleteReplacesOnlyCursorTokenAndRetainsPrefixes() {
        let query = SearchExpression(raw: "cat ~-do bird")
        let result = query.completing("dog", cursorUTF16: 8)
        XCTAssertEqual(result.text, "cat ~-dog bird")
        XCTAssertEqual(result.cursorUTF16, 9)
        let unicode = SearchExpression(raw: "猫 -ca")
        XCTAssertEqual(unicode.completing("cat", cursorUTF16: 5).text, "猫 -cat ")
        XCTAssertEqual(SearchExpression(raw: "🐾 ~ca dog").completing("cat", cursorUTF16: 6).text, "🐾 ~cat dog")
    }

    func testMediaHeadersAreRemovedOnCrossOriginRedirect() throws {
        let context = MediaRequestContext(identity: Identity(id: UUID(), host: "https://booru.example", username: "reader"),
                                          secrets: IdentitySecrets(apiKey: "key", headers: ["X-Token": "secret", "Cookie": "session=private"]))
        let same = try XCTUnwrap(context.apply(to: URLRequest(url: try XCTUnwrap(URL(string: "https://booru.example/image.jpg")))))
        XCTAssertNotNil(same.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(same.value(forHTTPHeaderField: "Cookie"), "session=private")
        var redirected = same
        redirected.url = URL(string: "https://cdn.example/image.jpg")
        let other = try XCTUnwrap(context.apply(to: redirected))
        XCTAssertNil(other.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(other.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(other.value(forHTTPHeaderField: "X-Token"))
    }
}
