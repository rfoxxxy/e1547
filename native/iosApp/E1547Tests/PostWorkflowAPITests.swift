import XCTest
@testable import E1547

@MainActor final class PostWorkflowAPITests: XCTestCase {
    private func client(session: String = UUID().uuidString, scenario: String? = nil) -> NativeAPI {
        var headers = ["X-Fixture-Session": session, "X-Fixture-Data": "workflow"]
        headers["X-Fixture-Scenario"] = scenario
        return NativeAPI(identity: Identity(id: UUID(), host: "http://127.0.0.1:18087", username: "reader"),
                         secrets: IdentitySecrets(apiKey: "test-key", headers: headers))
    }

    func testFavoriteOrderVoteRetractionAndFullPostEditAcrossSharedBridge() async throws {
        let api = client(); defer { api.close() }
        try await api.setFavorite(id: 1000, favorite: false)
        try await api.setFavorite(id: 1042, favorite: false)
        try await api.setFavorite(id: 1000, favorite: true)
        try await api.setFavorite(id: 1042, favorite: true)
        let favorites = try await api.posts(page: 1, limit: 75, query: ["tags": "fav:reader order:fav"])
        XCTAssertEqual(Array(favorites.posts.prefix(2).map(\.id)), [1042, 1000])
        let post = try await api.post(id: 1000)
        try await api.vote(id: post.id, score: 1, noUnvote: true)
        let upvoted = try await api.post(id: post.id)
        XCTAssertEqual(upvoted.vote, 1)
        try await api.vote(id: post.id, score: 1, noUnvote: false)
        let retracted = try await api.post(id: post.id)
        XCTAssertEqual(retracted.vote, 0)
        XCTAssertEqual(retracted.score, upvoted.score - 1)
        var edit = PostEdit(post: retracted)
        edit.tags = ["native_fixture_tag", "solo"]
        edit.rating = "q"; edit.description = "[b]Native fixture edit[/b]"
        edit.parentID = 1042; edit.sources = ["https://example.invalid/native-fixture"]
        edit.reason = " fixture reason "
        try await api.edit(id: post.id, fields: edit.fields)
        let saved = try await api.post(id: post.id)
        XCTAssertEqual(Set(saved.orderedTags), Set(edit.tags))
        XCTAssertEqual(saved.description, edit.description); XCTAssertEqual(saved.rating, "q")
        XCTAssertEqual(saved.parentID, 1042); XCTAssertEqual(saved.sources, edit.sources)
        try await api.edit(id: post.id, fields: [.init(name: "post[parent_id]", value: nil)])
        let cleared = try await api.post(id: post.id)
        XCTAssertNil(cleared.parentID)
    }

    func testSuccessfulHTTPFavoriteSurvivesFailedOptionalVoteAndFailedEditRestoresDraft() async throws {
        let api = client(scenario: "fail-vote"); defer { api.close() }
        let loaded = try await api.post(id: 1000)
        if loaded.favorited { try await api.setFavorite(id: loaded.id, favorite: false); _ = try await api.post(id: loaded.id) }
        let succeeded = await api.postMutations.favorite(id: loaded.id, api: api, upvote: true)
        XCTAssertTrue(succeeded); XCTAssertEqual(api.postMutations.posts[loaded.id]?.favorited, true)
        let server = try await api.post(id: loaded.id)
        XCTAssertTrue(server.favorited)
        let failure = client(scenario: "fail-write"); defer { failure.close() }
        let initial = try await failure.post(id: 1000)
        var edit = PostEdit(post: initial); edit.description = "unsaved native draft"
        let saved = await failure.postMutations.save(edit, api: failure)
        XCTAssertFalse(saved); XCTAssertEqual(failure.postMutations.posts[initial.id], initial)
        XCTAssertEqual(edit.description, "unsaved native draft")
    }

    func testWorkflowPoolPreservesOrderAndSkipsMissingIDAcrossMetadataPages() async throws {
        let api = client(); defer { api.close() }
        let pool = try await api.pool(id: 900001)
        XCTAssertEqual(pool.postIDs, [1042, 1000, 999999, 1021])
        let reader = OrderedPoolPosts(pool: pool, service: api)
        let first = try await reader.posts(page: 1, limit: 2, query: [:])
        let second = try await reader.posts(page: 2, limit: 2, query: [:])
        XCTAssertEqual(first.posts.map(\.id), [1042, 1000])
        XCTAssertEqual(second.posts.map(\.id), [1021]); XCTAssertEqual(second.rawCount, 2)
    }

    func testTagPreviewPreservesAliasAndNullableNewTagMetadata() async throws {
        let api = client(); defer { api.close() }
        let tags = try await api.previewTags("tag_1 tag_241 native_unknown_tag")
        XCTAssertEqual(tags.map(\.name), ["tag_1", "tag_241", "native_unknown_tag"])
        XCTAssertEqual(tags[0].tagID, 2855); XCTAssertEqual(tags[0].category, 0)
        XCTAssertEqual(tags[0].count, 4400560)
        XCTAssertEqual(tags[1].alias, "tag_242"); XCTAssertEqual(tags[1].displayName, "tag_242")
        XCTAssertNil(tags[2].tagID); XCTAssertNil(tags[2].count)
        XCTAssertTrue(tags[2].implies.isEmpty)
    }

    func testCloseSettlesNewMutationBridgeAndRejectsLatePublication() async throws {
        let api = client(scenario: "delayed-write")
        let post = try await api.post(id: 1000)
        let task = Task { await api.postMutations.favorite(id: post.id, api: api, upvote: false) }
        while !api.postMutations.busy.contains(post.id) { await Task.yield() }
        api.close()
        let success = await task.value
        XCTAssertFalse(success); XCTAssertTrue(api.postMutations.posts.isEmpty)
        do { try await api.setFavorite(id: 1000, favorite: true); XCTFail("Closed API must reject a new write") }
        catch let error as NativeAPIError { XCTAssertEqual(error, .closed) }
    }
}
