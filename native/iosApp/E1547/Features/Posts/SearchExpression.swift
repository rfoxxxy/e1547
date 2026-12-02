import Foundation

struct SearchExpression: Equatable, Sendable {
    var raw: String
    /// Top-level tokens keep groups, quotes and comments intact. A structured
    /// change replaces only the corresponding root metatag, never its siblings.
    var tokens: [String] {
        var result: [String] = [], token = "", depth = 0, quoted = false, escaped = false, comment = false
        for character in raw {
            if comment { token.append(character); continue }
            if escaped { token.append(character); escaped = false; continue }
            if quoted && character == "\\" { token.append(character); escaped = true; continue }
            if character == "\"" { quoted.toggle() }
            if !quoted {
                if character == "#", token.isEmpty { comment = true }
                if character == "(" { depth += 1 }
                if character == ")" { depth = max(0, depth - 1) }
                if character.isWhitespace && depth == 0 {
                    if !token.isEmpty { result.append(token); token = "" }
                    continue
                }
            }
            token.append(character)
        }
        if !token.isEmpty { result.append(token) }
        return result
    }
    func value(for key: String) -> String {
        let prefix = key + ":"
        guard let token = tokens.first(where: { $0.hasPrefix(prefix) }) else { return "" }
        let value = String(token.dropFirst(prefix.count))
        if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
            return String(value.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"")
        }
        return value
    }
    func setting(_ key: String, to value: String) -> Self {
        var tokens = tokens
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let encoded = value.contains(where: \.isWhitespace) ? "\"" + value.replacingOccurrences(of: "\"", with: "\\\"") + "\"" : value
        let replacement = key + ":" + encoded
        if let index = tokens.firstIndex(where: { $0.hasPrefix(key + ":") }) {
            if value.isEmpty { tokens.remove(at: index) } else { tokens[index] = replacement }
        } else if !value.isEmpty {
            tokens.insert(replacement, at: tokens.firstIndex(where: { $0.hasPrefix("#") }) ?? tokens.count)
        }
        return Self(raw: tokens.joined(separator: " "))
    }
    func appending(_ tag: String) -> Self {
        var tokens = tokens
        tokens.insert(tag, at: tokens.firstIndex(where: { $0.hasPrefix("#") }) ?? tokens.count)
        return Self(raw: tokens.joined(separator: " "))
    }

    func activeToken(cursorUTF16: Int) -> (range: NSRange, prefix: String, search: String) {
        let source = raw as NSString
        let cursor = min(max(cursorUTF16, 0), source.length)
        var lower = 0, upper = source.length
        for index in raw.indices {
            let character = raw[index]
            guard character.isWhitespace || character == "(" || character == ")" else { continue }
            let start = index.utf16Offset(in: raw)
            let end = raw.index(after: index).utf16Offset(in: raw)
            if end <= cursor { lower = end }
            else if start >= cursor { upper = start; break }
        }
        let token = source.substring(with: NSRange(location: lower, length: upper - lower))
        let prefix = String(token.prefix { $0 == "~" || $0 == "-" })
        return (NSRange(location: lower, length: upper - lower), prefix, String(token.dropFirst(prefix.count)))
    }
    /// An unterminated completion (a metatag name) leaves the cursor in the term for its value.
    func completing(_ tag: String, cursorUTF16: Int, terminated: Bool = true) -> (text: String, cursorUTF16: Int) {
        let token = activeToken(cursorUTF16: cursorUTF16)
        let replacement = token.prefix + tag
        var result = (raw as NSString).replacingCharacters(in: token.range, with: replacement)
        var end = token.range.location + replacement.utf16.count
        if terminated, end == result.utf16.count { result += " "; end += 1 }
        return (result, end)
    }
}
