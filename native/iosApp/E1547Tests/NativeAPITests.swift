import XCTest
import SharedAPI
@testable import E1547

@MainActor
final class NativeAPITests: XCTestCase {
    private func client() -> NativeAPI { NativeAPI(baseURL: "http://127.0.0.1:18087") }

    func testNullableFieldsAndDuplicateResolutionVariantsCrossTheBridge() async throws {
        let api = client()
        defer { api.close() }
        let post = try await api.post(id: 1)
        XCTAssertEqual(post.id, 1)
        XCTAssertNil(post.previewURL)
        XCTAssertFalse(post.favoriteStateKnown, "P0 post fixture omits is_favorited")
        XCTAssertFalse(post.favorited, "Keep the ordinary missing-field display fallback")
        XCTAssertEqual(post.fileURL?.path, "/media/sample.webm")
        XCTAssertEqual(post.mediaVariants.count, 2)
        XCTAssertTrue(post.mediaVariants.contains { $0.container == "webm" })
        XCTAssertTrue(post.mediaVariants.contains { $0.container == "mp4" })
        let mp4 = try XCTUnwrap(MediaPolicy.playbackVariant(in: post.mediaVariants))
        XCTAssertEqual(mp4.container, "mp4")
    }

    func testExplicitFavoriteWireStateCrossesTheBridgeAsKnown() async throws {
        let api = client(); defer { api.close() }
        let post = try await api.post(id: 1000)
        XCTAssertTrue(post.favoriteStateKnown)
    }

    func testOlderNativePostSnapshotsDefaultKnowledgeWithoutLosingExplicitUnknown() throws {
        var post = Post(id: 42, previewURL: nil, fileURL: nil, mediaVariants: [])
        XCTAssertTrue(post.favoriteStateKnown)
        post.favorited = true
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(post)) as? [String: Any])
        object.removeValue(forKey: "favoriteStateKnown")
        let older = try JSONDecoder().decode(Post.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(older.favoriteStateKnown); XCTAssertTrue(older.favorited)
        post.favoriteStateKnown = false
        let unknown = try JSONDecoder().decode(Post.self, from: JSONEncoder().encode(post))
        XCTAssertFalse(unknown.favoriteStateKnown); XCTAssertTrue(unknown.favorited)
    }

    func testHTTPAndPayloadFailuresRemainTyped() async throws {
        let api = client()
        defer { api.close() }
        do {
            _ = try await api.post(id: 2)
            XCTFail("Expected HTTP failure")
        } catch let error as NativeAPIError { XCTAssertEqual(error, .http(status: 403)) }
        do {
            _ = try await api.post(id: 4)
            XCTFail("Expected invalid payload")
        } catch let error as NativeAPIError { XCTAssertEqual(error, .invalidPayload) }
    }

    func testTaskCancellationSettlesSwiftBeforeDelayedHTTPCompletes() async throws {
        let api = client()
        defer { api.close() }
        let task = Task { try await api.post(id: 3) }
        try await Task.sleep(for: .milliseconds(100))
        let start = ContinuousClock.now
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError { }
        XCTAssertLessThan(start.duration(to: .now), .seconds(1))
    }

    func testClosedSessionCancelsWaiterAndRejectsNewRequests() async throws {
        let api = client()
        let task = Task { try await api.post(id: 3) }
        try await Task.sleep(for: .milliseconds(100))
        api.close()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation after close")
        } catch is CancellationError { }
        do {
            _ = try await api.post(id: 1)
            XCTFail("Expected closed session")
        } catch let error as NativeAPIError { XCTAssertEqual(error, .closed) }
    }

    func testAlreadyCancelledTaskDoesNotStartHTTP() async throws {
        let api = client()
        defer { api.close() }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await api.post(id: 3)
        }
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError { }
    }

    func testAuthenticatedAccountAndAnonymousStatusCrossTheSendableBoundary() async throws {
        let identity = Identity(id: UUID(), host: "http://127.0.0.1:18087", username: "reader")
        let api = NativeAPI(identity: identity, secrets: IdentitySecrets(apiKey: "test-key"))
        let anonymous = client()
        defer { api.close(); anonymous.close() }
        let status = try await anonymous.status()
        XCTAssertEqual(status, 200)
        let account = try await api.account(username: "reader")
        XCTAssertEqual(account.id, 42)
        XCTAssertEqual(account.name, "reader")
        XCTAssertEqual(account.blacklist, "gore\nyoung -rating:s")
        XCTAssertEqual(account.pageSize, 75)
        XCTAssertEqual(account.avatarID, 1)
    }

    func testWrongCredentialsForbiddenAndChallengeAreDistinct() async throws {
        let identity = Identity(id: UUID(), host: "http://127.0.0.1:18087", username: "reader")
        let wrong = NativeAPI(identity: identity, secrets: IdentitySecrets(apiKey: "wrong"))
        let valid = NativeAPI(identity: identity, secrets: IdentitySecrets(apiKey: "test-key"))
        defer { wrong.close(); valid.close() }
        do { _ = try await wrong.account(username: "reader"); XCTFail("Expected authentication error") }
        catch let error as NativeAPIError { XCTAssertEqual(error, .authentication) }
        do { _ = try await valid.account(username: "forbidden"); XCTFail("Expected ordinary forbidden") }
        catch let error as NativeAPIError { XCTAssertEqual(error, .http(status: 403)) }
        do { _ = try await valid.account(username: "challenge"); XCTFail("Expected challenge") }
        catch let error as NativeAPIError { XCTAssertEqual(error, .challenge) }
    }

    func testCloseSettlesNewAccountWaiterBeforeKotlinDisposal() async throws {
        let identity = Identity(id: UUID(), host: "http://127.0.0.1:18087", username: "reader")
        let api = NativeAPI(identity: identity, secrets: IdentitySecrets(apiKey: "test-key"))
        let task = Task { try await api.account(username: "delayed") }
        try await Task.sleep(for: .milliseconds(100))
        api.close()
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError { }
    }

    func testServerMediaURLsCannotEnterLocalLoaders() {
        for value in ["file:///private/secret.jpg", "content://photos/1", "data:image/png;base64,AA", "https://user:key@example.com/x", "http:/missing-host"] {
            XCTAssertNil(NativeAPI.remoteURL(value), value)
        }
        XCTAssertEqual(NativeAPI.remoteURL("https://cdn.example/image.jpg")?.host, "cdn.example")
        XCTAssertEqual(NativeAPI.remoteURL("http://127.0.0.1:18087/media/sample.mp4")?.scheme, "http")
    }

    func testKotlinDisposalSuppressesLateCompletion() async throws {
        let raw = ApiClient(baseUrl: "http://127.0.0.1:18087", userAgent: "e1547-ios-test")
        let callback = expectation(description: "Disposed client must not publish")
        callback.isInverted = true
        _ = raw.fetchPost(id: 3) { @Sendable _ in callback.fulfill() }
        try await Task.sleep(for: .milliseconds(100))
        raw.close()
        await fulfillment(of: [callback], timeout: 0.5)
    }

    func testCancellationBeforeContinuationInstallationAndLateResult() async throws {
        let pending = PendingRequest<Int>()
        pending.cancel()
        do {
            let _: Int = try await withCheckedThrowingContinuation { continuation in
                XCTAssertFalse(pending.install(continuation))
                pending.finish(.success(99))
                pending.cancel()
            }
            XCTFail("Expected cancellation")
        } catch is CancellationError { }
    }
}
