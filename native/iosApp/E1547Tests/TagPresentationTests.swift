import XCTest
@testable import E1547

@MainActor final class TagPresentationTests: XCTestCase {
    /// Values copied from the reference `TagCategory.colorFor`.
    func testCategoryColorsMatchTheReferencePerBrightness() {
        let expected: [(TagCategory, light: UInt32, dark: UInt32)] = [
            (.general, 0xFF4A9BE0, 0xFF9CC9F0),
            (.species, 0xFFFF7A1A, 0xFFFF8A3D),
            (.character, 0xFF2DB84A, 0xFF66CC6E),
            (.copyright, 0xFFD63ADF, 0xFFE366F0),
            (.meta, 0xFF4A4A4A, 0xFFF5F5F5),
            (.lore, 0xFF1F8A46, 0xFF2E9E4F),
            (.artist, 0xFFF7B500, 0xFFFFCA28),
            (.contributor, 0xFFA3A3A3, 0xFFA8A8A8),
            (.invalid, 0xFFF0384F, 0xFFFF4D6A),
        ]
        XCTAssertEqual(expected.count, TagCategory.allCases.count)
        for (category, light, dark) in expected {
            XCTAssertEqual(category.argb(dark: false), light, "\(category) light")
            XCTAssertEqual(category.argb(dark: true), dark, "\(category) dark")
        }
        XCTAssertEqual(TagCategory.unknownARGB, 0xFF9E9E9E, "Unknown categories stay grey like the reference")
    }

    func testCategoriesResolveByWireIDAndPostTagKey() {
        let ids: [Int: TagCategory] = [0: .general, 1: .artist, 2: .contributor, 3: .copyright, 4: .character,
                                       5: .species, 6: .invalid, 7: .meta, 8: .lore]
        for (id, category) in ids { XCTAssertEqual(TagCategory(id: id), category) }
        XCTAssertNil(TagCategory(id: 9)); XCTAssertNil(TagCategory(id: nil))
        XCTAssertEqual(TagCategory(name: "species"), .species)
        XCTAssertEqual(TagCategory(name: "Artist"), .artist)
        XCTAssertNil(TagCategory(name: "unknown"))
    }

    /// Live e621 sends every category, empty ones as `[]`.
    func testDetailSectionsSkipEmptyCategoriesInTheReferenceOrder() {
        let tags: [String: [String]] = [
            "lore": ["l"], "meta": ["m"], "invalid": [], "species": ["s"], "character": [], "copyright": ["c"],
            "contributor": [], "artist": ["a"], "general": ["g"], "zeta": ["z"], "custom": ["x"], "empty_unknown": [],
        ]
        XCTAssertEqual(TagCategory.sections(tags), ["general", "artist", "copyright", "species", "meta", "lore", "custom", "zeta"])
        XCTAssertEqual(TagCategory.sections(["General": ["g"], "artist": ["a"]]), ["General", "artist"],
                       "A key resolves case-insensitively and keeps its wire spelling")
        XCTAssertEqual(TagCategory.sections(["general": [], "meta": []]), [])
    }

    func testBlacklistLineWinsOverAnyFollow() {
        let follows = [saved("cat", .notify)]
        XCTAssertEqual(TagMark.resolve(tag: "cat", blacklist: "dog\n  cat  \n", follows: follows), .blacklisted)
        XCTAssertEqual(TagMark.resolve(tag: "cat", blacklist: "cat dog\n-cat", follows: follows), .notify,
                       "Only a whole blacklist line marks a tag")
    }

    func testFollowKindsUseTheCaseInsensitiveFollowLookup() {
        XCTAssertEqual(TagMark.resolve(tag: "cat", blacklist: "", follows: [saved("Cat", .update)]), .update)
        XCTAssertEqual(TagMark.resolve(tag: "cat", blacklist: "", follows: [saved("CAT", .bookmark)]), .bookmark)
        XCTAssertEqual(TagMark.resolve(tag: "cat", blacklist: "", follows: [saved("Cat", .update), saved("cat", .notify)]), .notify,
                       "An exact match wins over an older case variant")
        XCTAssertNil(TagMark.resolve(tag: "cat", blacklist: "", follows: [saved("cat dog", .notify)]))
        XCTAssertNil(TagMark.resolve(tag: "cat", blacklist: "", follows: []))
    }

    private func saved(_ expression: String, _ kind: SavedExpression.Kind) -> SavedExpression {
        SavedExpression(id: UUID(), identityID: UUID(), expression: expression, title: nil, alias: nil, kind: kind,
                        latestPostID: nil, unseenCount: nil, thumbnail: nil, updatedAt: nil)
    }
}
