import XCTest
@testable import E1547

/// Reference batched avatars (cdce9778, 26ade36b, 148be195, c201a5ea), as the Android port loads them.
@MainActor final class CommunityAvatarTests: XCTestCase {
    private final class Service: CommunityAvatarServing {
        var users: [Int64: NativeUser] = [:]
        var posts: [Int64: Post] = [:]
        var userQueries: [(limit: Int, ids: String)] = []
        var postQueries: [(limit: Int, tags: String)] = []
        var failUsers = false
        var failPosts = false
        func users(page: Int, limit: Int, query: [String: String]) async throws -> [NativeUser] {
            let ids = query["search[id]"] ?? ""
            userQueries.append((limit, ids))
            if failUsers { throw NativeAPIError.transport }
            return ids.split(separator: ",").compactMap { Int64($0).flatMap { users[$0] } }
        }
        func posts(page: Int, limit: Int, query: [String: String]) async throws -> PostPage {
            let tags = query["tags"] ?? ""
            postQueries.append((limit, tags))
            if failPosts { throw NativeAPIError.transport }
            let ids = tags.split(separator: " ").first?.dropFirst("id:".count).split(separator: ",").compactMap { Int64($0) } ?? []
            let found = ids.compactMap { posts[$0] }
            return PostPage(posts: found, page: page, rawCount: found.count)
        }
    }

    private func user(_ id: Int64, avatar: Int64?, cropped: Bool = false) -> NativeUser {
        NativeUser(id: id, name: "user_\(id)", avatarID: avatar, hasCroppedAvatar: cropped, about: nil, artInfo: nil, createdAt: "",
                   level: "Member", favoriteCount: 0, editCount: 0, uploadCount: 0, forumCount: 0, commentCount: 0)
    }
    private func post(_ id: Int64, tags: [String] = [], deleted: Bool = false) -> Post {
        var post = Post(id: id, previewURL: URL(string: "https://static.example/data/preview/\(id).jpg"),
                        fileURL: URL(string: "https://static.example/data/\(id).jpg"), mediaVariants: [])
        post.tags = ["general": tags]; post.isDeleted = deleted
        return post
    }
    private func fixture() -> Service {
        let service = Service()
        service.users = [1: user(1, avatar: 10), 2: user(2, avatar: 20), 3: user(3, avatar: nil), 4: user(4, avatar: 10)]
        service.posts = [10: post(10), 20: post(20)]
        return service
    }

    func testEachPageFetchesItsAuthorsAndTheirAvatarPostsInOneRequestEach() async {
        let service = fixture(), avatars = CommunityAvatars(service: service, owner: UUID())
        avatars.load([1, 2, 1, 3, 5])
        await avatars.waitForLoading()
        XCTAssertEqual(service.userQueries.map(\.ids), ["1,2,3,5"])
        XCTAssertEqual(service.userQueries.map(\.limit), [4], "The limit is the number of ids")
        XCTAssertEqual(service.postQueries.map(\.tags), ["id:10,20 status:any"], "Hidden avatar posts are included")
        XCTAssertEqual(service.postQueries.map(\.limit), [2])
        XCTAssertEqual(avatars.state(for: 1, blacklist: ""), .image(URL(string: "https://static.example/data/preview/10.jpg")!))
        XCTAssertEqual(avatars.state(for: 3, blacklist: ""), .none, "No avatar")
        XCTAssertEqual(avatars.state(for: 5, blacklist: ""), .none, "An author missing from the answer")
        XCTAssertEqual(avatars.state(for: 6, blacklist: ""), .loading, "Never asked")
    }

    func testKnownAuthorsAndAvatarsAreCachedById() async {
        let service = fixture(), avatars = CommunityAvatars(service: service, owner: UUID())
        avatars.load([1, 2]); await avatars.waitForLoading()
        avatars.load([2, 1]); await avatars.waitForLoading()
        XCTAssertEqual(service.userQueries.count, 1, "A refresh with the same authors asks nothing")
        avatars.load([2, 4]); await avatars.waitForLoading()
        XCTAssertEqual(service.userQueries.map(\.ids), ["1,2", "4"])
        XCTAssertEqual(service.postQueries.map(\.tags), ["id:10,20 status:any"], "A shared avatar post is fetched once")
        XCTAssertEqual(avatars.state(for: 4, blacklist: ""), avatars.state(for: 1, blacklist: ""))
    }

    func testAFailedBatchIsAskedAgainByALaterPage() async {
        let service = fixture(), avatars = CommunityAvatars(service: service, owner: UUID())
        service.failUsers = true
        avatars.load([1]); await avatars.waitForLoading()
        XCTAssertEqual(avatars.state(for: 1, blacklist: ""), .loading, "Still a placeholder")
        service.failUsers = false
        avatars.load([1]); await avatars.waitForLoading()
        XCTAssertEqual(service.userQueries.map(\.ids), ["1", "1"])
        XCTAssertEqual(avatars.state(for: 1, blacklist: ""), .image(URL(string: "https://static.example/data/preview/10.jpg")!))

        service.failPosts = true
        avatars.load([2]); await avatars.waitForLoading()
        XCTAssertEqual(avatars.state(for: 2, blacklist: ""), .loading)
        service.failPosts = false
        avatars.load([2]); await avatars.waitForLoading()
        XCTAssertEqual(service.userQueries.map(\.ids), ["1", "1", "2"], "A known author is not asked again")
        XCTAssertEqual(service.postQueries.map(\.tags).suffix(2), ["id:20 status:any", "id:20 status:any"], "Only the failed avatar post is")
        XCTAssertEqual(avatars.state(for: 2, blacklist: ""), .image(URL(string: "https://static.example/data/preview/20.jpg")!))
    }

    func testBlacklistedOrDeletedAvatarPostsKeepThePlaceholder() async {
        let service = fixture()
        service.posts = [10: post(10, tags: ["cat"]), 20: post(20, deleted: true)]
        let avatars = CommunityAvatars(service: service, owner: UUID())
        avatars.load([1, 2]); await avatars.waitForLoading()
        XCTAssertEqual(avatars.state(for: 1, blacklist: "dog\ncat"), .none)
        XCTAssertNotEqual(avatars.state(for: 1, blacklist: "dog"), .none)
        XCTAssertEqual(avatars.state(for: 2, blacklist: ""), .none, "A deleted avatar post is never shown")
    }

    func testACroppedAvatarUsesTheServerCrop() async {
        let service = fixture()
        service.users[1] = user(1, avatar: 10, cropped: true)
        let avatars = CommunityAvatars(service: service, owner: UUID())
        avatars.load([1]); await avatars.waitForLoading()
        XCTAssertEqual(avatars.state(for: 1, blacklist: ""), .image(URL(string: "https://static.example/data/avatars/1.jpg?t=10")!))
    }

    func testLargePagesAreSplitAtTheSitePageLimit() async {
        let service = Service(), avatars = CommunityAvatars(service: service, owner: UUID())
        avatars.load((1...(Int64(CommunityAvatars.batchLimit) + 1)).map { $0 })
        await avatars.waitForLoading()
        XCTAssertEqual(service.userQueries.map(\.limit), [CommunityAvatars.batchLimit, 1])
        XCTAssertEqual(CommunityAvatars.batchLimit, 320)
    }

    func testACancelledBookStopsAsking() async {
        let service = fixture(), avatars = CommunityAvatars(service: service, owner: UUID())
        avatars.cancel()
        avatars.load([1]); await avatars.waitForLoading()
        XCTAssertTrue(service.userQueries.isEmpty)
    }

    func testThePlaceholderShowsTheNamesInitial() {
        XCTAssertEqual(CommunityAvatar.initial("bob"), "B")
        XCTAssertEqual(CommunityAvatar.initial("_underscore"), "U")
        XCTAssertEqual(CommunityAvatar.initial("9lives"), "9")
        XCTAssertEqual(CommunityAvatar.initial(""), "?")
    }
}
