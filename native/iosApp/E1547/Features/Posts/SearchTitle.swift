import SwiftUI

/// The reference's post search titles that differ from the route's own title.
enum SearchTitle: Equatable {
    /// One uploader's posts; `nil` is the signed-in account's own uploads.
    case uploads(String?)

    /// Reference `_PostPageTitle`: the first top-level `user:` term names the uploader, unless
    /// `order:rank` or a `fav:` term claims the title first. A term without a value is no term.
    static func of(_ query: String, username: String?) -> SearchTitle? {
        let terms = SearchExpression(raw: query).tokens.compactMap { token -> (key: String, value: String)? in
            guard let colon = token.firstIndex(of: ":") else { return nil }
            let value = String(token[token.index(after: colon)...])
            return value.isEmpty ? nil : (String(token[..<colon]), value)
        }
        func term(_ key: String) -> String? { terms.first { $0.key == key }?.value }
        if term("order") == "rank" || term("fav") != nil { return nil }
        guard let uploader = term("user") else { return nil }
        if let username, !username.isEmpty, uploader.caseInsensitiveCompare(username) == .orderedSame { return .uploads(nil) }
        return .uploads(uploader)
    }

    var text: Text {
        switch self {
        case .uploads(nil): Text("profile.uploads")
        case .uploads(let name?): Text("search.title.uploadsOf \(name)")
        }
    }
}
