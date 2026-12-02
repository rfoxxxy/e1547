import XCTest
@testable import E1547

final class FaviconTests: XCTestCase {
    func testALinkFindsItsSiteByHostAliasOrParent() {
        XCTAssertEqual(Favicons.host(for: "https://www.furaffinity.net/view/1"), "furaffinity.net")
        XCTAssertEqual(Favicons.host(for: "https://x.com/artist/status/1"), "twitter.com")
        XCTAssertEqual(Favicons.host(for: "https://pbs.twimg.com/media/a.png"), "twitter.com")
        XCTAssertEqual(Favicons.host(for: "https://d.furaffinity.net/art/a.png"), "furaffinity.net")
        XCTAssertEqual(Favicons.host(for: "https://pawb.fun/@artist"), "mastodon.social")
        XCTAssertEqual(Favicons.host(for: "https://www.bilibili.com/opus/1"), "bilibili.com")
        XCTAssertEqual(Favicons.host(for: "HTTPS://I.PXIMG.NET/img/1.png"), "pixiv.net")
        XCTAssertEqual(Favicons.host(for: "https://us-east.host.bsky.network/x"), "bsky.app")
        XCTAssertNil(Favicons.host(for: "https://example.org/a"))
        XCTAssertNil(Favicons.host(for: "https://a.b.pixiv.net/a"), "Only one label up")
        XCTAssertNil(Favicons.host(for: "furaffinity.net/view/1"), "A source without a scheme has no host")
        XCTAssertNil(Favicons.host(for: "Drawn at a convention"))
    }

    func testTablesAreTheReferenceTables() {
        XCTAssertEqual(Favicons.hosts.count, 101)
        XCTAssertEqual(Favicons.aliases.count, 53)
        for (alias, host) in Favicons.aliases { XCTAssertTrue(Favicons.hosts.contains(host), alias) }
    }

    func testEveryHostHasABundledIcon() {
        for host in Favicons.hosts.sorted() {
            XCTAssertNotNil(Favicons.image(for: host), host)
        }
    }

    func testBundledIconsAreTheReferenceFiles() throws {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let app = tests.deletingLastPathComponent().appending(path: "E1547/Resources/Favicons")
        let reference = tests.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "assets/icon/favicons")
        let files = try FileManager.default.contentsOfDirectory(atPath: app.path()).filter { $0.hasSuffix(".png") }.sorted()
        XCTAssertEqual(files, Favicons.hosts.map { $0 + ".png" }.sorted())
        for file in files {
            XCTAssertEqual(try Data(contentsOf: app.appending(path: file)), try Data(contentsOf: reference.appending(path: file)), file)
        }
    }
}
