import XCTest
@testable import E1547

@MainActor final class PostMutationTests: XCTestCase {
    func testAllFourteenReferenceEditCases() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "post-edit", withExtension: "json", subdirectory: "behavior"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 14)
        for item in cases {
            let label = item["id"] as? String ?? ""
            let input = try XCTUnwrap(item["input"] as? [String: Any])
            let raw = try XCTUnwrap(input["post"] as? [String: Any])
            let rawEdit = try XCTUnwrap(input["edit"] as? [String: Any])
            var post = value()
            post.tags = try XCTUnwrap(raw["tags"] as? [String: [String]])
            post.rating = try XCTUnwrap(raw["rating"] as? String)
            post.description = try XCTUnwrap(raw["description"] as? String)
            post.sources = try XCTUnwrap(raw["sources"] as? [String])
            post.parentID = (raw["parentId"] as? NSNumber)?.int64Value
            var edit = PostEdit(post: post)
            edit.tags = try XCTUnwrap(rawEdit["tags"] as? [String])
            edit.rating = try XCTUnwrap(rawEdit["rating"] as? String)
            edit.description = try XCTUnwrap(rawEdit["description"] as? String)
            edit.sources = try XCTUnwrap(rawEdit["sources"] as? [String])
            edit.parentID = (rawEdit["parentId"] as? NSNumber)?.int64Value
            edit.reason = rawEdit["editReason"] as? String ?? ""
            if item["operation"] as? String == "applyTo" {
                let result = edit.applying(to: post)
                let actual: [String: Any] = ["tags": result.tags, "rating": result.rating, "description": result.description,
                    "sources": result.sources, "parentId": result.parentID.map { $0 as Any } ?? NSNull()]
                XCTAssertTrue(NSDictionary(dictionary: actual).isEqual(to: try XCTUnwrap(item["expected"] as? [String: Any])), label)
            } else if item["expected"] is NSNull { XCTAssertTrue(edit.fields.isEmpty, label) }
            else {
                let actual = Dictionary(uniqueKeysWithValues: edit.fields.map { ($0.name, $0.value.map { $0 as Any } ?? NSNull()) })
                XCTAssertTrue(NSDictionary(dictionary: actual).isEqual(to: try XCTUnwrap(item["expected"] as? [String: Any])), label)
            }
        }
    }

    func testFavoriteFailureRollsBackButOptionalVoteFailurePreservesFavorite() async {
        let service = MutationFixture(), store = PostMutationStore()
        let post = value(); store.ingest([post]); service.value = post
        service.failFavorite = true
        let failed = await store.favorite(id: post.id, api: service, upvote: false)
        XCTAssertFalse(failed); XCTAssertEqual(store.posts[post.id], post)
        XCTAssertEqual(store.errors[post.id], .transport)
        service.failFavorite = false; service.failVote = true
        let succeeded = await store.favorite(id: post.id, api: service, upvote: true)
        XCTAssertTrue(succeeded)
        XCTAssertEqual(store.posts[post.id]?.favorited, true)
        XCTAssertEqual(store.posts[post.id]?.favoriteCount, post.favoriteCount + 1)
        XCTAssertEqual(store.posts[post.id]?.vote, post.vote)
        XCTAssertNil(store.errors[post.id])
        XCTAssertEqual(service.operations, ["favorite:true", "favorite:true", "vote:1:true"])
    }

    func testVoteReplacementRetractionAndRollback() async {
        let service = MutationFixture(), store = PostMutationStore()
        var post = value(); post.vote = -1; post.score = 5; store.ingest([post]); service.value = post
        _ = await store.vote(id: post.id, score: 1, api: service)
        XCTAssertEqual(store.posts[post.id]?.score, 7); XCTAssertEqual(store.posts[post.id]?.vote, 1)
        _ = await store.vote(id: post.id, score: 1, api: service)
        XCTAssertEqual(store.posts[post.id]?.score, 6); XCTAssertEqual(store.posts[post.id]?.vote, 0)
        service.failVote = true
        _ = await store.vote(id: post.id, score: -1, api: service)
        XCTAssertEqual(store.posts[post.id]?.score, 6); XCTAssertEqual(store.posts[post.id]?.vote, 0)
    }

    func testDuplicateSubmitAndLateCompletionAfterIdentityCloseAreIgnored() async throws {
        let service = MutationFixture(), store = PostMutationStore()
        service.delay = true; let post = value(); store.ingest([post]); service.value = post
        let task = Task { await store.favorite(id: post.id, api: service, upvote: false) }
        while service.operations.isEmpty { await Task.yield() }
        let duplicate = await store.favorite(id: post.id, api: service, upvote: false)
        XCTAssertFalse(duplicate); XCTAssertEqual(service.operations.count, 1)
        store.close()
        let late = await task.value
        XCTAssertFalse(late); XCTAssertTrue(store.posts.isEmpty); XCTAssertTrue(store.errors.isEmpty)
    }

    func testEditFailureRestoresSnapshotAndRetainsReusableDraftWhileUnchangedDoesNotWrite() async {
        let service = MutationFixture(), store = PostMutationStore()
        let post = value(); store.ingest([post]); service.value = post
        var edit = PostEdit(post: post)
        let unchanged = await store.save(edit, api: service)
        XCTAssertTrue(unchanged); XCTAssertTrue(service.operations.isEmpty)
        edit.parentID = nil; edit.description = "new draft"; edit.reason = " reason "
        service.failEdit = true
        let failed = await store.save(edit, api: service)
        XCTAssertFalse(failed); XCTAssertEqual(store.posts[post.id], post)
        XCTAssertEqual(edit.description, "new draft")
        XCTAssertTrue(edit.fields.contains(.init(name: "post[parent_id]", value: nil)))
        service.failEdit = false; service.value = edit.applying(to: post)
        let success = await store.save(edit, api: service)
        XCTAssertTrue(success); XCTAssertEqual(store.posts[post.id]?.description, "new draft")
        XCTAssertNil(store.posts[post.id]?.parentID)
    }

    func testResponseStartedBeforeMutationCannotOverwriteAcceptedState() async {
        let service = MutationFixture(), store = PostMutationStore()
        let post = value(); store.ingest([post]); service.value = post
        let observed = store.revision
        _ = await store.favorite(id: post.id, api: service, upvote: false)
        store.ingest([post], observedRevision: observed)
        XCTAssertEqual(store.posts[post.id]?.favorited, true)
    }

    func testReadStartedDuringPendingWriteCannotOverwriteItsAcceptedResult() async {
        let service = MutationFixture(), store = PostMutationStore()
        let post = value(); store.ingest([post]); service.value = post; service.delay = true
        let write = Task { await store.favorite(id: post.id, api: service, upvote: false) }
        while service.operations.isEmpty { await Task.yield() }
        XCTAssertTrue(store.busy.contains(post.id))
        let observedWhilePending = store.revision
        let accepted = await write.value
        XCTAssertTrue(accepted)
        store.ingest([post], observedRevision: observedWhilePending)
        XCTAssertEqual(store.posts[post.id]?.favorited, true)
        XCTAssertEqual(store.posts[post.id]?.favoriteCount, post.favoriteCount + 1)
    }

    func testCanonicalQueueReconciliationWaitsForForegroundWriterAndInvalidatesFavorites() async {
        let writer = MutationFixture(), reader = CanonicalFixture(), store = PostMutationStore()
        let post = value(); store.ingest([post]); writer.value = post; writer.delay = true
        var accepted = post; accepted.favorited = true; accepted.favoriteCount += 1
        reader.responses = [accepted]
        let write = Task { await store.favorite(id: post.id, api: writer, upvote: false) }
        while writer.operations.isEmpty { await Task.yield() }
        let before = store.favoriteRevision
        let reconcile = Task { await store.reconcileAfterWrites(id: post.id, api: reader) }
        await Task.yield()
        XCTAssertEqual(reader.reads, 0)
        _ = await write.value
        let reconciled = await reconcile.value
        XCTAssertTrue(reconciled)
        XCTAssertEqual(reader.reads, 1)
        XCTAssertEqual(store.posts[post.id], accepted)
        XCTAssertNotEqual(store.favoriteRevision, before)
    }

    func testCanonicalReconciliationRetriesAReadOverlappedByANewerWrite() async {
        let writer = MutationFixture(), reader = CanonicalFixture(), store = PostMutationStore()
        let post = value(); store.ingest([post]); writer.value = post
        var accepted = post; accepted.favorited = true; accepted.favoriteCount += 1
        reader.responses = [post, accepted]; reader.holdFirst = true
        let reconcile = Task { await store.reconcileAfterWrites(id: post.id, api: reader) }
        while reader.firstRead == nil { await Task.yield() }
        _ = await store.favorite(id: post.id, api: writer, upvote: false)
        reader.firstRead?.resume(); reader.firstRead = nil
        let reconciled = await reconcile.value
        XCTAssertTrue(reconciled)
        XCTAssertEqual(reader.reads, 2)
        XCTAssertEqual(store.posts[post.id], accepted)
    }

    func testClosingIdentitySettlesCanonicalWaitersWithoutReadingAnotherSession() async {
        let writer = MutationFixture(), reader = CanonicalFixture(), store = PostMutationStore()
        let post = value(); store.ingest([post]); writer.value = post; writer.delay = true
        let write = Task { await store.favorite(id: post.id, api: writer, upvote: false) }
        while writer.operations.isEmpty { await Task.yield() }
        let reconcile = Task { await store.reconcileAfterWrites(id: post.id, api: reader) }
        await Task.yield(); store.close()
        let reconciled = await reconcile.value
        XCTAssertFalse(reconciled); XCTAssertEqual(reader.reads, 0)
        _ = await write.value
        XCTAssertTrue(store.posts.isEmpty)
    }

    func testFavoriteRollbackPreservesIndependentlyAcceptedCommentCount() async {
        let api = MutationFixture(), store = PostMutationStore()
        let post = value(); store.ingest([post]); api.value = post
        api.delay = true; api.failFavorite = true
        let task = Task { await store.favorite(id: post.id, api: api, upvote: false) }
        while api.operations.isEmpty { await Task.yield() }
        store.incrementCommentCount(id: post.id)
        let success = await task.value
        XCTAssertFalse(success)
        XCTAssertEqual(store.posts[post.id]?.favorited, post.favorited)
        XCTAssertEqual(store.posts[post.id]?.commentCount, post.commentCount + 1)
    }

    func testAcceptedFavoriteEstablishesKnowledgeAndFailureRestoresUnknownMarker() async {
        let writer = MutationFixture(), store = PostMutationStore()
        var post = value(); post.favoriteStateKnown = false
        store.ingest([post]); writer.value = post; writer.failFavorite = true
        let rejected = await store.favorite(id: post.id, api: writer, upvote: false)
        XCTAssertFalse(rejected); XCTAssertEqual(store.posts[post.id]?.favoriteStateKnown, false)
        XCTAssertEqual(store.posts[post.id]?.favorited, false)
        writer.failFavorite = false
        let accepted = await store.favorite(id: post.id, api: writer, upvote: false)
        XCTAssertTrue(accepted); XCTAssertEqual(store.posts[post.id]?.favoriteStateKnown, true)
        XCTAssertEqual(store.posts[post.id]?.favorited, true)
        post.commentCount += 1
        store.ingest([post]); store.ingest([post])
        XCTAssertEqual(store.posts[post.id]?.favoriteStateKnown, true)
        XCTAssertEqual(store.posts[post.id]?.favorited, true)
        XCTAssertEqual(store.posts[post.id]?.commentCount, post.commentCount)
    }

    func testUnknownToUnknownReadKeepsOrdinaryDisplayFallbackBehavior() {
        let store = PostMutationStore()
        var first = value(); first.favoriteStateKnown = false; first.favorited = true
        store.ingest([first])
        var next = first; next.favorited = false
        store.ingest([next])
        XCTAssertEqual(store.posts[first.id]?.favorited, false)
        XCTAssertEqual(store.posts[first.id]?.favoriteStateKnown, false)
    }

    func testUnknownCanonicalResponseDoesNotConfirmOrEraseAcceptedFavorite() async {
        let reader = CanonicalFixture(), store = PostMutationStore()
        var accepted = value(); accepted.favorited = true
        store.ingest([accepted])
        var unknown = accepted; unknown.favoriteStateKnown = false; unknown.favorited = false
        reader.responses = [unknown]
        reader.onRead = { store.ingest([$0]) } // Mirrors NativeAPI's ordinary read ingestion.
        let revision = store.favoriteRevision
        let unknownResult = await store.reconcileAfterWrites(id: accepted.id, api: reader)
        XCTAssertFalse(unknownResult); XCTAssertEqual(store.favoriteRevision, revision)
        XCTAssertEqual(store.posts[accepted.id]?.favorited, true)
        XCTAssertEqual(store.posts[accepted.id]?.favoriteStateKnown, true)
        var known = unknown; known.favoriteStateKnown = true
        reader.responses.append(known)
        let knownResult = await store.reconcileAfterWrites(id: accepted.id, api: reader)
        XCTAssertTrue(knownResult); XCTAssertEqual(store.posts[accepted.id]?.favorited, false)
        XCTAssertNotEqual(store.favoriteRevision, revision)
    }

    private func value() -> Post {
        var post = Post(id: 1000, previewURL: nil, fileURL: nil, mediaVariants: [])
        post.tags = ["general": ["cat", "solo"], "artist": ["tester"]]
        post.favoriteCount = 5; post.parentID = 9; post.description = "old"
        return post
    }
}

@MainActor private final class CanonicalFixture: PostServing {
    var responses: [Post] = []
    var reads = 0
    var holdFirst = false
    var firstRead: CheckedContinuation<Void, Never>?
    var onRead: ((Post) -> Void)?
    func post(id: Int64) async throws -> Post {
        let index = reads; reads += 1
        if holdFirst, index == 0 { await withCheckedContinuation { firstRead = $0 } }
        let value = responses[index]; onRead?(value); return value
    }
    func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage { throw NativeAPIError.validation }
}

@MainActor private final class MutationFixture: PostWriting {
    var value = Post(id: 1000, previewURL: nil, fileURL: nil, mediaVariants: [])
    var failFavorite = false, failVote = false, failEdit = false, delay = false
    var operations: [String] = []
    func setFavorite(id: Int64, favorite: Bool) async throws {
        operations.append("favorite:\(favorite)")
        if delay { await withCheckedContinuation { continuation in DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { continuation.resume() } } }
        if failFavorite { throw NativeAPIError.transport }
    }
    func vote(id: Int64, score: Int, noUnvote: Bool) async throws {
        operations.append("vote:\(score):\(noUnvote)")
        if failVote { throw NativeAPIError.transport }
    }
    func edit(id: Int64, fields: [PostEditField]) async throws {
        operations.append("edit")
        if failEdit { throw NativeAPIError.transport }
    }
    func post(id: Int64) async throws -> Post { value }
}
