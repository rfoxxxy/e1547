import XCTest
@testable import E1547

@MainActor final class CommunityWorkflowTests: XCTestCase {
    private func api(session: String = UUID().uuidString, scenario: String? = nil) -> NativeAPI {
        var headers = ["X-Fixture-Session": session, "X-Fixture-Data": "workflow"]
        headers["X-Fixture-Scenario"] = scenario
        return NativeAPI(identity: Identity(id: UUID(), host: "http://127.0.0.1:18087", username: "reader"),
                         secrets: IdentitySecrets(apiKey: "test-key", headers: headers))
    }
    func testUserWikiAndDirectReplyReadAcrossNativeBoundary() async throws {
        let api = api(); defer { api.close() }
        let user = try await api.user(lookup: "3044")
        XCTAssertEqual(user.id, 3044); XCTAssertEqual(user.name, "user_34")
        let named = try await api.user(lookup: "user_34")
        XCTAssertEqual(named, user)
        let wiki = try await api.wiki(lookup: "2974")
        XCTAssertEqual(wiki.title, "Title 4"); XCTAssertFalse(wiki.body.isEmpty)
        let reply = try await api.reply(id: 1224)
        XCTAssertEqual(reply.topicID, 1140); XCTAssertEqual(reply.creatorID, 42)
        let topic = try await api.topic(id: reply.topicID)
        XCTAssertFalse(topic.locked)
        do { _ = try await api.wiki(lookup: "missing-native-wiki"); XCTFail("A missing wiki remains a distinct not-found response") }
        catch let failure as NativeAPIError { XCTAssertEqual(failure, .http(status: 404)) }
    }
    func testCommentCreateEditVoteAndCountReconciliation() async throws {
        let api = api(); defer { api.close() }
        let post = try await api.post(id: 1000)
        try await api.createComment(postID: 1000, body: "[b]Native comment[/b]")
        XCTAssertEqual(api.postMutations.posts[1000]?.commentCount, post.commentCount + 1)
        let comments = try await api.comments(page: 1, limit: 75, query: ["search[post_id]": "1000", "search[order]": "id_desc", "group_by": "comment"])
        let created = try XCTUnwrap(comments.first { $0.body == "[b]Native comment[/b]" })
        XCTAssertEqual(created.creatorID, 42)
        try await api.updateComment(id: created.id, body: "Edited native comment")
        let edited = try await api.comment(id: created.id)
        XCTAssertEqual(edited.body, "Edited native comment"); XCTAssertNotNil(edited.updatedAt)
        let up = try await api.voteComment(id: created.id, score: 1, noUnvote: false)
        XCTAssertEqual(up.ours, 1)
        let retract = try await api.voteComment(id: created.id, score: 1, noUnvote: false)
        XCTAssertEqual(retract.ours, 0); XCTAssertEqual(retract.score, up.score - 1)
        do { try await api.updateComment(id: 1098, body: "Not my comment"); XCTFail("Foreign comments cannot be edited") }
        catch let failure as NativeAPIError { XCTAssertEqual(failure, .http(status: 403)) }
    }
    func testReplyCreateEditAndLockedTopicRestrictions() async throws {
        let api = api(); defer { api.close() }
        let before = try await api.topic(id: 1140)
        try await api.createReply(topicID: 1140, body: "Native reply")
        let after = try await api.topic(id: 1140)
        XCTAssertEqual(after.responseCount, before.responseCount + 1)
        let replies = try await api.replies(page: 1, limit: 75, query: ["search[topic_id]": "1140", "search[order]": "id_desc"])
        let created = try XCTUnwrap(replies.first { $0.body == "Native reply" })
        try await api.updateReply(id: created.id, body: "[quote]Edited reply[/quote]")
        let edited = try await api.reply(id: created.id)
        XCTAssertEqual(edited.body, "[quote]Edited reply[/quote]")
        let locked = try await api.topic(id: 1168)
        XCTAssertTrue(locked.locked)
        do { try await api.createReply(topicID: locked.id, body: "Cannot send"); XCTFail("Locked topic must reject new replies") }
        catch let failure as NativeAPIError { XCTAssertEqual(failure, .validation) }
        do { try await api.updateReply(id: 1231, body: "Not my reply"); XCTFail("Foreign replies cannot be edited") }
        catch let failure as NativeAPIError { XCTAssertEqual(failure, .http(status: 403)) }
    }
    func testTicketCategoriesAndFlagParentUseDistinctWireContracts() async throws {
        let session = UUID().uuidString, api = api(session: session)
        defer { api.close() }
        XCTAssertEqual(PostReportCategory.rating.rawValue, 6)
        XCTAssertEqual(PostReportCategory.file.rawValue, 5)
        XCTAssertEqual(PostReportCategory.source.rawValue, 4)
        XCTAssertEqual(PostReportCategory.description.rawValue, 3)
        XCTAssertEqual(PostReportCategory.note.rawValue, 2)
        XCTAssertEqual(PostReportCategory.tagging.rawValue, 1)
        for category in PostReportCategory.allCases {
            try await api.createTicket(type: "post", id: 1000, reason: "Native fixture reason", category: category.rawValue)
        }
        let replyTarget = ReportTarget(kind: .reply, id: 1224)
        XCTAssertEqual(replyTarget.ticketType, "forum")
        try await api.createTicket(type: replyTarget.ticketType, id: replyTarget.id, reason: "Native reply report", category: nil)
        try await api.createFlag(postID: 1000, reason: "inferior", parentID: 1042)
        try await api.createFlag(postID: 1000, reason: "corrupt", parentID: 1042)
        let flags = try await api.flags(page: 1, limit: 75, query: ["search[post_id]": "1000"])
        XCTAssertTrue(flags.contains { $0.reason == "inferior" }); XCTAssertTrue(flags.contains { $0.reason == "corrupt" })
        let records = try await mutations(session: session)
        let inferior = try XCTUnwrap(records.first { ($0["fields"] as? [String: String])?["post_flag[reason_name]"] == "inferior" })
        XCTAssertEqual((inferior["fields"] as? [String: String])?["post_flag[parent_id]"], "1042")
        let corrupt = try XCTUnwrap(records.first { ($0["fields"] as? [String: String])?["post_flag[reason_name]"] == "corrupt" })
        XCTAssertNil((corrupt["fields"] as? [String: String])?["post_flag[parent_id]"])
        XCTAssertEqual(records.filter { $0["path"] as? String == "/tickets" }.count, 7)
        do { try await api.createFlag(postID: 1000, reason: "inferior", parentID: nil); XCTFail("Inferior flag requires its parent") }
        catch let failure as NativeAPIError { XCTAssertEqual(failure, .validation) }
    }
    func testFailedWritesRemainTypedAndDoNotInvalidateAcceptedCommunityState() async throws {
        let api = api(scenario: "fail-write"); defer { api.close() }
        let revision = api.community.revision
        do { try await api.createComment(postID: 1000, body: "Unsaved draft"); XCTFail("Expected fixture write failure") }
        catch { XCTAssertEqual(api.community.revision, revision) }
        let comments = try await api.comments(page: 1, limit: 75, query: ["search[post_id]": "1000"])
        XCTAssertFalse(comments.contains { $0.body == "Unsaved draft" })
    }
    private func mutations(session: String) async throws -> [[String: Any]] {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:18087/__mutations")!)
        request.setValue(session, forHTTPHeaderField: "X-Fixture-Session")
        request.setValue("workflow", forHTTPHeaderField: "X-Fixture-Data")
        let client = URLSession(configuration: .ephemeral)
        defer { client.invalidateAndCancel() }
        let (data, _) = try await client.data(for: request)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    }
}
