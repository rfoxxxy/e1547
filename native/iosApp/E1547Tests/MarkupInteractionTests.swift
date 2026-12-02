import SwiftUI
import UIKit
import XCTest
@testable import E1547

@MainActor final class MarkupInteractionTests: XCTestCase {
    func testHiddenSpoilerHasOnlyItsRevealActionAndRevealedLinksKeepTheirDestinations() throws {
        let paragraph = try XCTUnwrap(DTextParser.parse("Intro [spoiler]Before \"Open post\":/posts/42 and \"External\":https://example.test after[/spoiler]").children.first)
        let key = "/root/0/inline1"
        let toggle = try XCTUnwrap(URL(string: "dtext-spoiler://toggle" + key))
        let hidden = dtextAttributed(paragraph.children, path: "root/0", revealed: [])
        XCTAssertFalse(String(hidden.characters).contains("Open post"))
        XCTAssertEqual(Set(hidden.runs.compactMap(\.link)), [toggle])

        let revealed = dtextAttributed(paragraph.children, path: "root/0", revealed: [key])
        var destinations: [String: URL] = [:]
        for run in revealed.runs {
            if let url = run.link { destinations[String(revealed[run.range].characters)] = url }
        }
        XCTAssertEqual(destinations["Open post"]?.relativeString, "/posts/42")
        XCTAssertEqual(destinations["External"]?.absoluteString, "https://example.test")
        XCTAssertTrue(destinations.contains { $0.key.contains("Before") && $0.value == toggle })
        XCTAssertTrue(destinations.contains { $0.key.contains("after") && $0.value == toggle })
    }

    func testLinkStylingInsideARevealedSpoilerDoesNotRestoreTheSpoilerAction() throws {
        let paragraph = try XCTUnwrap(DTextParser.parse("Intro [spoiler]\"[b]Styled post[/b]\":[/posts/42][/spoiler]").children.first)
        let rendered = dtextAttributed(paragraph.children, path: "root/0", revealed: ["/root/0/inline1"])
        XCTAssertEqual(String(rendered.characters), "Intro Styled post")
        XCTAssertEqual(Set(rendered.runs.compactMap { $0.link?.relativeString }), ["/posts/42"])
        XCTAssertTrue(rendered.runs.filter { $0.link != nil }.allSatisfy { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
    }

    func testImplicitTopUsesTheOwningScrollViewsInsetAndPreservesItsHorizontalPosition() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 240, height: 200))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentInset.top = 16
        scroll.contentSize = CGSize(width: 480, height: 2_000)
        controller.view.addSubview(scroll)
        let document = UIView(frame: CGRect(x: 0, y: 900, width: 1, height: 1))
        scroll.addSubview(document)
        window.layoutIfNeeded()
        scroll.setContentOffset(CGPoint(x: 60, y: 700), animated: false)
        let registry = DTextAnchorRegistry()
        registry.register(document, names: [], documentRoot: true)
        registry.request("TOP")
        for _ in 0..<100 where abs(scroll.contentOffset.y + 16) > 0.5 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(scroll.contentOffset.y, -16, accuracy: 0.5)
        XCTAssertEqual(scroll.contentOffset.x, 60, accuracy: 0.5)
    }

    func testImplicitTopSkipsAnExpandedPreviewToScrollItsOuterForm() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        let outer = UIScrollView(frame: CGRect(x: 0, y: 0, width: 240, height: 200))
        outer.contentInsetAdjustmentBehavior = .never
        outer.contentInset.top = 12
        outer.contentSize = CGSize(width: 480, height: 2_000)
        controller.view.addSubview(outer)
        let preview = UIScrollView(frame: CGRect(x: 0, y: 900, width: 240, height: 500))
        preview.contentInsetAdjustmentBehavior = .never
        preview.contentSize = CGSize(width: 240, height: 480)
        outer.addSubview(preview)
        let document = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        preview.addSubview(document)
        window.layoutIfNeeded()
        outer.setContentOffset(CGPoint(x: 48, y: 700), animated: false)
        let registry = DTextAnchorRegistry()
        registry.register(document, names: [], documentRoot: true)
        registry.request("top")
        for _ in 0..<100 where abs(outer.contentOffset.y + 12) > 0.5 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(outer.contentOffset.y, -12, accuracy: 0.5)
        XCTAssertEqual(outer.contentOffset.x, 48, accuracy: 0.5)
        XCTAssertEqual(preview.contentOffset.y, 0, accuracy: 0.5)
    }
}
