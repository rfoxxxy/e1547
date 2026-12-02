import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import E1547

@MainActor final class NativeLocalizationTests: XCTestCase {
    func testCompiledEnglishPluralsUseNumericArguments() {
        let locale = Locale(identifier: "en_US")
        let examples = [(0, "posts", "replies"), (1, "post", "reply"), (2, "posts", "replies"), (5, "posts", "replies"), (21, "posts", "replies")]
        for (count, posts, replies) in examples {
            XCTAssertEqual(AppQuantity.poolPosts.string(count, formattingLocale: locale), "\(count) \(posts)")
            XCTAssertEqual(AppQuantity.forumReplies.string(count, formattingLocale: locale), "\(count) \(replies)")
            XCTAssertEqual(AppQuantity.unseenPosts.string(count, formattingLocale: locale), "\(count) new \(posts)")
        }
    }

    func testUnseenThresholdCopyPreservesTheActualCountAndPlusSuffix() {
        let locale = Locale(identifier: "en_US")
        for count in [5, 21] {
            XCTAssertEqual(AppQuantity.unseenPostsAtLeast.string(count, formattingLocale: locale), "\(count)+ new posts")
        }
    }

    func testEnglishFallbackKeepsEnglishGrammarWithNonEnglishFormattingLocales() {
        // Resolve compiled resources without changing AppleLanguages, the app
        // environment or device preferences. Russian 21 and French 0 must use
        // English "other", even though their formatting locales select "one".
        for identifier in ["ru_RU", "fr_FR", "ar_EG@numbers=arab"] {
            let locale = Locale(identifier: identifier)
            for count in [0, 1, 2, 5, 21] {
                let number = count.formatted(.number.grouping(.never).locale(locale))
                let posts = count == 1 ? "post" : "posts"
                let replies = count == 1 ? "reply" : "replies"
                XCTAssertEqual(AppQuantity.poolPosts.string(count, formattingLocale: locale), "\(number) \(posts)", identifier)
                XCTAssertEqual(AppQuantity.forumReplies.string(count, formattingLocale: locale), "\(number) \(replies)", identifier)
                XCTAssertEqual(AppQuantity.unseenPosts.string(count, formattingLocale: locale), "\(number) new \(posts)", identifier)
                XCTAssertEqual(AppQuantity.notificationPosts.string(count, formattingLocale: locale), "\(number) new \(posts)", identifier)
            }
            for count in [5, 21] {
                let number = count.formatted(.number.grouping(.never).locale(locale))
                XCTAssertEqual(AppQuantity.unseenPostsAtLeast.string(count, formattingLocale: locale), "\(number)+ new posts", identifier)
            }
        }
    }

    func testRegionalDigitsArePreservedWhileGrammarUsesTheSupportedAppLanguage() {
        let locale = Locale(identifier: "ar_EG@numbers=arab")
        XCTAssertEqual(AppQuantity.poolPosts.string(21, formattingLocale: locale), "٢١ posts")
        XCTAssertEqual(AppQuantity.notificationPosts.string(21, formattingLocale: locale), "٢١ new posts")
        XCTAssertEqual(AppQuantity.unseenPostsAtLeast.string(21, formattingLocale: locale), "٢١+ new posts")
    }

    func testSwiftUIQuantityTextRendersEnglishPluralWithItsOwnFormattingEnvironment() throws {
        let examples: [(AppQuantity, Int, String, String)] = [
            (.poolPosts, 21, "ru_RU", "21 posts"),
            (.forumReplies, 0, "fr_FR", "0 replies"),
            (.unseenPosts, 1, "fr_FR", "1 new post"),
            (.unseenPostsAtLeast, 21, "ar_EG@numbers=arab", "٢١+ new posts")
        ]
        for (quantity, count, identifier, expected) in examples {
            let locale = Locale(identifier: identifier)
            // Render the actual SwiftUI consumer, not merely a Foundation
            // string, and compare it with an independently specified label.
            let actual = try render(AppQuantityText(quantity, count: count), locale: locale)
            let reference = try render(Text(verbatim: expected), locale: locale)
            XCTAssertEqual(actual, reference, identifier)
        }
    }

    private func render<Content: View>(_ content: Content, locale: Locale) throws -> Data {
        let renderer = ImageRenderer(content: content
            .font(.system(size: 18))
            .foregroundStyle(Color.black)
            .fixedSize()
            .padding(4)
            .background(Color.white)
            .environment(\.locale, locale)
            .environment(\.colorScheme, .light))
        renderer.scale = 1
        return try XCTUnwrap(renderer.uiImage?.pngData())
    }
}
