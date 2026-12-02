import XCTest
@testable import E1547

final class ProfileStatsTests: XCTestCase {
    private func user() -> NativeUser {
        NativeUser(id: 42, name: "uploader", avatarID: nil, hasCroppedAvatar: false, about: nil, artInfo: nil, createdAt: "",
                   level: "Member", favoriteCount: 2, editCount: 0, uploadCount: 1, forumCount: 0, commentCount: 0)
    }
    private func rows(_ user: NativeUser) -> [String: String] {
        Dictionary(uniqueKeysWithValues: ProfileStats.rows(user).map { ($0.label, $0.value) })
    }

    func testAProfileListsWhatTheServerKnowsAndLeavesOutEmptyCounts() {
        var user = user()
        user.poolEditCount = 0; user.wikiEditCount = 31
        user.uploadKarma = 12; user.uploadSlots = 7
        user.positiveFeedback = 3; user.negativeFeedback = 1
        user.canApprovePosts = true; user.verified = false
        let stats = ProfileStats.rows(user)
        XCTAssertEqual(stats.map(\.label), ["profile.wikiEdits", "profile.uploadKarma", "profile.uploadSlots",
                                            "profile.feedback", "profile.permissions", "profile.status"])
        let values = rows(user)
        XCTAssertEqual(values["profile.wikiEdits"], "31")
        XCTAssertEqual(values["profile.uploadKarma"], "12")
        XCTAssertEqual(values["profile.uploadSlots"], "7")
        XCTAssertEqual(values["profile.feedback"], "3 positive, 0 neutral, 1 negative")
        XCTAssertEqual(values["profile.permissions"], "approve posts")
        XCTAssertEqual(values["profile.status"], "unactivated")
    }

    func testAnOrdinaryProfileShowsNoExtraLines() {
        XCTAssertEqual(ProfileStats.rows(user()), [])
        var user = user()
        user.positiveFeedback = 0; user.neutralFeedback = 0; user.negativeFeedback = 0
        user.artistEditCount = 0; user.noteEditCount = 0
        XCTAssertEqual(ProfileStats.rows(user), [], "Zero edits and zero feedback stay hidden")
    }

    func testEveryEditCountAndKarmaWhenKnown() {
        var user = user()
        user.poolEditCount = 1; user.artistEditCount = 2; user.wikiEditCount = 3; user.noteEditCount = 1200
        user.uploadKarma = 0
        XCTAssertEqual(ProfileStats.rows(user).map(\.label),
                       ["profile.poolEdits", "profile.artistEdits", "profile.wikiEdits", "profile.noteEdits", "profile.uploadKarma"])
        XCTAssertEqual(rows(user)["profile.noteEdits"], 1200.formatted())
        XCTAssertEqual(rows(user)["profile.uploadKarma"], "0", "Known karma shows even at zero")
    }

    func testFreeUploadersHaveNoSlotsAndBothPermissions() {
        var user = user()
        user.uploadSlots = 10; user.canUploadFree = true; user.canApprovePosts = true; user.banned = true
        let values = rows(user)
        XCTAssertNil(values["profile.uploadSlots"])
        XCTAssertEqual(values["profile.permissions"], "approve posts, unrestricted uploads")
        XCTAssertEqual(values["profile.status"], "banned")
        user.verified = false
        XCTAssertEqual(rows(user)["profile.status"], "banned, unactivated")
        user.neutralFeedback = 1
        XCTAssertEqual(rows(user)["profile.feedback"], "0 positive, 1 neutral, 0 negative")
    }

    func testEveryLabelIsInTheCatalog() {
        var user = user()
        user.poolEditCount = 1; user.artistEditCount = 1; user.wikiEditCount = 1; user.noteEditCount = 1
        user.uploadKarma = 1; user.uploadSlots = 1; user.positiveFeedback = 1
        user.canApprovePosts = true; user.banned = true
        let labels = ProfileStats.rows(user).map(\.label)
        XCTAssertEqual(labels.count, 9)
        for label in labels { XCTAssertNotEqual(String(localized: String.LocalizationValue(label)), label) }
    }

    func testStatsCrossTheBridge() async throws {
        let api = await NativeAPI(baseURL: "http://127.0.0.1:18087")
        let fetched = try await api.users(page: 1, limit: 1, query: ["search[name_matches]": "user_34*"])
        await api.close()
        let user = try XCTUnwrap(fetched.first)
        XCTAssertEqual(user.name, "user_34")
        XCTAssertNil(user.uploadSlots, "The list payload omits upload slots")
        XCTAssertNil(user.poolEditCount)
        XCTAssertEqual(user.noteEditCount, 0)
        XCTAssertEqual(user.uploadKarma, 0)
        XCTAssertTrue(user.verified)
        XCTAssertFalse(user.canUploadFree)
    }
}
