import Foundation

/// The reference blacklist is line-OR, token-AND, with optional (~) groups and
/// independent inversion (-). Filtering never changes the server's raw page count.
enum BlacklistMatcher {
    static func deniers(for post: Post, rules: [String]) -> [String] {
        rules.compactMap { rule in
            var line = rule.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            if let comment = line.range(of: " #") { line = String(line[..<comment.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard !line.isEmpty else { return nil }
            var hasOptional = false, optionalMatch = false
            for part in line.split(separator: " ") {
                var token = part[...], inverted = false, optional = false
                while let first = token.first, first == "-" || first == "~" {
                    inverted = inverted || first == "-"; optional = optional || first == "~"
                    token.removeFirst()
                }
                if token.isEmpty { continue }
                let matches = hasTag(String(token), post: post) != inverted
                if optional { hasOptional = true; optionalMatch = optionalMatch || matches }
                else if !matches { return nil }
            }
            return !hasOptional || optionalMatch ? line : nil
        }
    }

    static func hasTag(_ tag: String, post: Post) -> Bool {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count > 1 {
            let value = String(parts[1])
            switch parts[0] {
            case "id": return Int64(value) == post.id
            case "rating": return value == post.rating || value == ["s": "safe", "q": "questionable", "e": "explicit"][post.rating]
            case "type": return value == post.fileExtension.lowercased()
            case "width": return matchesNumber(value, number: Int64(post.width))
            case "height": return matchesNumber(value, number: Int64(post.height))
            case "filesize": return matchesNumber(expandSizeUnits(value), number: post.fileSize)
            case "score": return matchesNumber(value, number: Int64(post.score))
            case "favcount": return matchesNumber(value, number: Int64(post.favoriteCount))
            case "fav": return post.favorited
            case "status": return value == "deleted" && post.isDeleted
            case "uploader", "user":
                return value.hasPrefix("!") ? Int64(value.dropFirst()) == post.uploaderID : value == post.uploaderName?.lowercased()
            case "userid": return matchesNumber(value, number: post.uploaderID)
            case "username": return value == post.uploaderName?.lowercased()
            case "pool": return Int64(value).map(post.poolIDs.contains) ?? false
            case "tagcount": return matchesNumber(value, number: Int64(post.tags.values.reduce(0) { $0 + $1.count }))
            default: break
            }
        }
        if tag.contains("*") {
            let pattern = "^" + NSRegularExpression.escapedPattern(for: tag).replacingOccurrences(of: "\\*", with: ".*") + "$"
            return post.tags.values.joined().contains { $0.range(of: pattern, options: .regularExpression) != nil }
        }
        return post.tags.values.contains { $0.contains(tag) }
    }

    static func matchesNumber(_ expression: String, number: Int64) -> Bool {
        if let exact = Int64(expression) { return number == exact }
        for operation in ["<=", "=<", ">=", "=>", "<", ">"] where expression.hasPrefix(operation) {
            guard let value = Int64(expression.dropFirst(operation.count).trimmingCharacters(in: .whitespaces)) else { return false }
            switch operation {
            case "<=", "=<": return number <= value
            case ">=", "=>": return number >= value
            case "<": return number < value
            default: return number > value
            }
        }
        let range = expression.components(separatedBy: "..")
        guard range.count == 2 else { return false }
        let lower = Int64(range[0]), upper = Int64(range[1])
        guard lower != nil || range[0].isEmpty, upper != nil || range[1].isEmpty,
              lower != nil || upper != nil else { return false }
        return (lower.map { number >= $0 } ?? true) && (upper.map { number <= $0 } ?? true)
    }

    private static func expandSizeUnits(_ value: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "(\\d+(?:\\.\\d+)?)\\s*(kb|mb|b)", options: .caseInsensitive) else { return value }
        var result = value
        for match in regex.matches(in: value, range: NSRange(value.startIndex..., in: value)).reversed() {
            guard let range = Range(match.range, in: value), let numberRange = Range(match.range(at: 1), in: value),
                  let unitRange = Range(match.range(at: 2), in: value), let number = Double(value[numberRange]) else { continue }
            let unit = value[unitRange].lowercased()
            let bytes = number * (unit == "mb" ? 1_048_576 : unit == "kb" ? 1024 : 1)
            guard bytes.isFinite, bytes < Double(Int64.max) else { continue }
            result.replaceSubrange(range, with: String(Int64(bytes)))
        }
        return result
    }
}
