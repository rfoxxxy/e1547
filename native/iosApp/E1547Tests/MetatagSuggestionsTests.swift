import XCTest
@testable import E1547

@MainActor final class MetatagSuggestionsTests: XCTestCase {
    private final class Service: MetatagSearchServing {
        var tags: [PostTag] = []
        var poolNames: [String] = []
        var userNames: [String] = []
        var tagSearches: [String] = []
        var poolQueries: [(limit: Int, query: [String: String])] = []
        var userQueries: [(limit: Int, query: [String: String])] = []
        func autocomplete(_ search: String) async throws -> [PostTag] {
            tagSearches.append(search)
            return tags.filter { $0.name.hasPrefix(search) }
        }
        func pool(id: Int64) async throws -> NativePool { throw NativeAPIError.invalidPayload }
        func pools(page: Int, limit: Int, query: [String: String]) async throws -> [NativePool] {
            poolQueries.append((limit, query))
            let typed = query["search[name_matches]"] ?? ""
            return poolNames.filter { $0.hasPrefix(typed) }.enumerated().map {
                NativePool(id: Int64($0.offset), name: $0.element, description: "", postIDs: [], postCount: 0,
                           active: true, createdAt: "", updatedAt: nil)
            }
        }
        func users(page: Int, limit: Int, query: [String: String]) async throws -> [NativeUser] {
            userQueries.append((limit, query))
            let typed = (query["search[name_matches]"] ?? "").replacingOccurrences(of: "*", with: "")
            return userNames.filter { $0.hasPrefix(typed) }.map {
                NativeUser(id: 1, name: $0, avatarID: nil, hasCroppedAvatar: false, about: nil, artInfo: nil, createdAt: "",
                           level: "", favoriteCount: 0, editCount: 0, uploadCount: 0, forumCount: 0, commentCount: 0)
            }
        }
    }

    private func names(_ term: String, _ service: Service = Service()) async throws -> [String] {
        try await MetatagSuggestions.suggest(term, service: service).map(\.name)
    }

    func testTablesAreTheReferenceTables() throws {
        let reference = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appending(path: "lib/tag/data/meta.dart")
        let source = try String(contentsOf: reference, encoding: .utf8)
        func list(_ declaration: String) throws -> [String] {
            let start = try XCTUnwrap(source.range(of: declaration))
            let close = declaration.hasSuffix("[") ? "]" : "}"
            let end = try XCTUnwrap(source.range(of: close, range: start.upperBound..<source.endIndex))
            return source[start.upperBound..<end.lowerBound].matches(of: /'([^']+)'/).map { String($0.output.1) }
        }
        XCTAssertEqual(Metatags.tagCategoryNames, try list("tagCategoryNames = ["))
        XCTAssertEqual(Metatags.names, try list("metatagNames = ["))
        XCTAssertEqual(Metatags.orderValues, try list("orderMetatagValues = ["))
        XCTAssertEqual(Metatags.fileTypeValues, try list("fileTypeMetatagValues = ["))
        XCTAssertEqual(Metatags.userNames, Set(try list("userMetatagNames = {")))
        XCTAssertEqual(Metatags.names.count, 78)
        XCTAssertEqual(Metatags.suggestionLimit, 10)
        XCTAssertEqual(Metatags.minLength, 3)
    }

    func testFixedValuesSuggestThoseThatStartAsTyped() async throws {
        let rating = try await names("rating:")
        XCTAssertEqual(rating, ["rating:explicit", "rating:questionable", "rating:safe"])
        let order = try await names("order:sc")
        XCTAssertEqual(order, ["order:score", "order:score_asc"])
        let status = try await names("status:de")
        XCTAssertEqual(status, ["status:deleted"])
        let all = try await names("order:")
        XCTAssertEqual(all.count, Metatags.suggestionLimit, "Fixed values stop at the suggestion limit")
        XCTAssertEqual(all.first, "order:artist_tags")
    }

    func testNegationIsLeftToTheCompletedToken() async throws {
        let negated = try await names("-rating:s")
        XCTAssertEqual(negated, ["rating:safe"])
        let completed = SearchExpression(raw: "tag_1 -rating:s").completing("rating:safe", cursorUTF16: 15)
        XCTAssertEqual(completed.text, "tag_1 -rating:safe ")
    }

    func testFlashIsTheSWFFileType() async throws {
        let flash = try await names("type:flash")
        XCTAssertEqual(flash, ["type:swf"])
    }

    func testBareFileTypeComesBeforeTagsAndNamesLast() async throws {
        let service = Service()
        service.tags = [PostTag(id: 1, name: "webm_tag", count: 5, category: 0), PostTag(id: 2, name: "order_tag", count: 2, category: 7)]
        let webm = try await names("webm", service)
        XCTAssertEqual(webm, ["type:webm", "webm_tag"])
        let found = try await MetatagSuggestions.suggest("ord", service: service)
        XCTAssertEqual(found.map(\.name), ["order_tag", "order:"])
        XCTAssertEqual(found.map(\.complete), [true, false], "A metatag name waits for its value")
        XCTAssertEqual(found.last?.category, TagCategory.meta.rawValue)
        XCTAssertNil(found.last?.count)
        XCTAssertEqual(found.first?.count, 2)
    }

    func testShortOrQualifiedTermsSkipTagSearch() async throws {
        let service = Service()
        let short = try await names("ca", service)
        XCTAssertEqual(short, [])
        let unknown = try await names("foo:bar", service)
        XCTAssertEqual(unknown, [])
        XCTAssertEqual(service.tagSearches, [], "The reference's tag lookup refuses short and colon terms")
        let vote = try await names("vote:abc", service)
        XCTAssertEqual(vote, [], "Other known metatags have no suggestions")
        let names = MetatagSuggestions.nameMatches("vote")
        XCTAssertEqual(names, ["votedup", "voteup", "voteddown", "votedown", "voted", "vote"].map { $0 + ":" })
        let three = try await MetatagSuggestions.suggest("vote", service: service)
        XCTAssertEqual(three.map(\.name), ["votedup:", "voteup:", "voteddown:"], "At most three names")
    }

    func testCategoryMetatagSearchesTagsByItsValue() async throws {
        let service = Service()
        service.tags = [PostTag(id: 1, name: "wolf", count: 9, category: 5)]
        let found = try await names("species:wol", service)
        XCTAssertEqual(found, ["wolf"])
        let short = try await names("species:wo", service)
        XCTAssertEqual(short, [])
        XCTAssertEqual(service.tagSearches, ["wol"])
    }

    func testUserMetatagsSearchUsersByNamePrefix() async throws {
        let service = Service()
        service.userNames = ["user_34", "user_35", "user_36", "other"]
        let found = try await names("fav:user_3", service)
        XCTAssertEqual(found, ["fav:user_34", "fav:user_35", "fav:user_36"])
        XCTAssertEqual(service.userQueries.map(\.limit), [10])
        XCTAssertEqual(service.userQueries.first?.query, ["search[name_matches]": "user_3*", "search[order]": "post_upload_count"])
        let short = try await names("fav:us", service)
        XCTAssertEqual(short, [])
        let starred = try await names("user:u**", service)
        XCTAssertEqual(starred, [], "Wildcards do not count toward the minimum")
        let deleter = try await names("-DELETER:user_35", service)
        XCTAssertEqual(deleter, ["deleter:user_35"], "Names are matched case-insensitively and keep their sign")
        XCTAssertEqual(service.userQueries.count, 2)
    }

    func testPoolMetatagSearchesPoolsByName() async throws {
        let service = Service()
        service.poolNames = ["Pool_alpha", "Other"]
        let found = try await names("pool:Pool_a ", service)
        XCTAssertEqual(found, ["pool:Pool_alpha"])
        XCTAssertEqual(service.poolQueries.map(\.limit), [10])
        XCTAssertEqual(service.poolQueries.first?.query, ["search[name_matches]": "Pool_a", "search[order]": "post_count"])
        let short = try await names("pool:Po", service)
        XCTAssertEqual(short, [])
    }

    func testIncompleteCompletionWaitsForItsValue() {
        let named = SearchExpression(raw: "tag_1 ord").completing("order:", cursorUTF16: 9, terminated: false)
        XCTAssertEqual(named.text, "tag_1 order:")
        XCTAssertEqual(named.cursorUTF16, 12)
        let middle = SearchExpression(raw: "~ord cat").completing("order:", cursorUTF16: 4, terminated: false)
        XCTAssertEqual(middle.text, "~order: cat")
        XCTAssertEqual(middle.cursorUTF16, 7)
        let value = SearchExpression(raw: "tag_1 -order:sc").completing("order:score_asc", cursorUTF16: 15)
        XCTAssertEqual(value.text, "tag_1 -order:score_asc ")
    }

    func testFixtureUsersCrossTheBridge() async throws {
        let api = NativeAPI(baseURL: "http://127.0.0.1:18087")
        defer { api.close() }
        let found = try await MetatagSuggestions.suggest("fav:user_3", service: api)
        XCTAssertEqual(found.map(\.name), ["fav:user_34", "fav:user_35", "fav:user_36"])
    }
}
