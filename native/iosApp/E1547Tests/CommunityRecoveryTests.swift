import XCTest
@testable import E1547

@MainActor final class CommunityRecoveryTests: XCTestCase {
    func testDraftOwnershipSurvivesSessionReplacementButNotIdentityReplacement() {
        let identity = Identity(id: UUID(), host: "https://e926.net", username: "reader")
        let draft = CommunityDraft(body: "unsaved text", editingID: 1077, owner: identity)
        XCTAssertTrue(draft.belongs(to: Identity(id: identity.id, host: identity.host, username: identity.username)))
        XCTAssertFalse(draft.belongs(to: Identity(id: identity.id, host: identity.host, username: "someone_else")))
        XCTAssertFalse(draft.belongs(to: Identity(id: UUID(), host: identity.host, username: identity.username)))
        XCTAssertEqual(draft.body, "unsaved text"); XCTAssertEqual(draft.editingID, 1077)
        let navigation = AppNavigation(defaults: UserDefaults(suiteName: "recovery.test.\(UUID())")!)
        let request = PostEditorRequest(post: Post(id: 1000, previewURL: nil, fileURL: nil, mediaVariants: []), identity: identity)
        navigation.postEditor = request
        navigation.resetPaths()
        XCTAssertEqual(navigation.postEditor?.id, request.id, "Gallery path resets cannot destroy the stable editor request")
    }
    func testMissingLoadedCommentEditingTargetFetchesAndUpdatesNeverCreates() async throws {
        let api = RecoveryCommunityFixture()
        let model = CommunityListModel<NativeComment>(fetch: { _ in [] })
        try await CommunitySubmission.comment(body: "retained edit", editingID: 1077, postID: 1000, currentUserID: 42, api: api, model: model)
        XCTAssertEqual(api.operations, ["get-comment:1077", "update-comment:1077:retained edit"])
    }
    func testMissingLoadedReplyEditingTargetFetchesAndUpdatesNeverCreates() async throws {
        let api = RecoveryCommunityFixture()
        let model = CommunityListModel<NativeReply>(fetch: { _ in [] })
        try await CommunitySubmission.reply(body: "retained reply", editingID: 1224, topicID: 1140, currentUserID: 42, locked: false, api: api, model: model)
        XCTAssertEqual(api.operations, ["get-reply:1224", "update-reply:1224:retained reply"])
    }
    func testMissingOrForeignEditingTargetFailsWithoutCreating() async {
        let api = RecoveryCommunityFixture()
        let model = CommunityListModel<NativeComment>(fetch: { _ in [] })
        api.missing = true
        do { try await CommunitySubmission.comment(body: "retained edit", editingID: 1077, postID: 1000, currentUserID: 42, api: api, model: model); XCTFail("Expected missing target") }
        catch let error as NativeAPIError { XCTAssertEqual(error, .http(status: 404)) }
        catch { XCTFail("Unexpected error") }
        api.missing = false; api.creatorID = 7
        do { try await CommunitySubmission.comment(body: "retained edit", editingID: 1077, postID: 1000, currentUserID: 42, api: api, model: model); XCTFail("Expected foreign target") }
        catch let error as NativeAPIError { XCTAssertEqual(error, .authentication) }
        catch { XCTFail("Unexpected error") }
        XCTAssertEqual(api.operations, ["get-comment:1077", "get-comment:1077"])
    }
    func testLockedMemberCannotCreateOrEditReply() async {
        let api = RecoveryCommunityFixture()
        let model = CommunityListModel<NativeReply>(fetch: { _ in [] })
        for id in [nil, Int64(1224)] {
            do { try await CommunitySubmission.reply(body: "draft", editingID: id, topicID: 1140, currentUserID: 42, locked: true, api: api, model: model); XCTFail("Locked body write must fail") }
            catch let error as NativeAPIError { XCTAssertEqual(error, .validation) }
            catch { XCTFail("Unexpected error") }
        }
        XCTAssertTrue(api.operations.isEmpty)
    }
}

@MainActor private final class RecoveryCommunityFixture: CommunityWriting {
    var operations: [String] = []
    var missing = false
    var creatorID: Int64 = 42
    func comment(id: Int64) async throws -> NativeComment {
        operations.append("get-comment:\(id)")
        if missing { throw NativeAPIError.http(status: 404) }
        return NativeComment(id: id, postID: 1000, body: "before", creatorID: creatorID, creatorName: "reader", createdAt: "", updatedAt: nil, score: 0, vote: nil, warning: nil, hidden: false)
    }
    func reply(id: Int64) async throws -> NativeReply {
        operations.append("get-reply:\(id)")
        if missing { throw NativeAPIError.http(status: 404) }
        return NativeReply(id: id, topicID: 1140, body: "before", creatorID: creatorID, creatorName: "reader", createdAt: "", updatedAt: nil, updaterID: nil, updaterName: nil, warning: nil, hidden: false)
    }
    func createComment(postID: Int64, body: String) async throws { operations.append("create-comment") }
    func updateComment(id: Int64, body: String) async throws { operations.append("update-comment:\(id):\(body)") }
    func createReply(topicID: Int64, body: String) async throws { operations.append("create-reply") }
    func updateReply(id: Int64, body: String) async throws { operations.append("update-reply:\(id):\(body)") }
}
