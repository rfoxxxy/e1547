import Foundation
import SwiftUI

/// Plural grammar belongs to the resolved app language; number presentation
/// belongs to the caller's regional locale. Neither changes the app environment.
enum AppQuantity {
    case poolPosts
    case forumReplies
    case unseenPosts
    case unseenPostsAtLeast
    case notificationPosts

    func string(_ count: Int, formattingLocale: Locale = .current, bundle: Bundle = .main) -> String {
        let language = bundle.preferredLocalizations.first ?? bundle.developmentLocalization ?? "en"
        let number = count.formatted(.number.grouping(.never).locale(formattingLocale))
        let resource: String.LocalizationValue
        // Plural entries use argument 1 as the numeric selector and argument 2
        // as the formatted number. The lower-bound label needs no plural choice.
        switch self {
        case .poolPosts: resource = "pool.postCount \(count) \(number)"
        case .forumReplies: resource = "forum.replyCount \(count) \(number)"
        case .unseenPosts: resource = "follow.unseen \(count) \(number)"
        case .unseenPostsAtLeast: resource = "follow.unseenAtLeast \(number)"
        case .notificationPosts: resource = "follow.notification.body \(count) \(number)"
        }
        return String(localized: resource, bundle: bundle, locale: Locale(identifier: language))
    }
}

struct AppQuantityText: View {
    let quantity: AppQuantity
    let count: Int
    @Environment(\.locale) private var locale

    init(_ quantity: AppQuantity, count: Int) {
        self.quantity = quantity
        self.count = count
    }

    var body: some View {
        // The catalog was already resolved with the supported app language.
        // Native Text must not select a second plural using its environment.
        Text(verbatim: quantity.string(count, formattingLocale: locale))
    }
}
