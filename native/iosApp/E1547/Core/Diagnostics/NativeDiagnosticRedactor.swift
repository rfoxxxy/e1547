import Foundation

struct NativeDiagnosticRedactor: Sendable {
    static let replacement = "[redacted]"
    private static let sensitiveParts = ["auth", "cookie", "credential", "key", "login", "password", "passwd", "secret", "session", "token"]

    func isSensitive(_ key: String) -> Bool {
        let decoded = key.removingPercentEncoding ?? key
        let normalized = decoded.lowercased().filter { $0.isLetter || $0.isNumber }
        return Self.sensitiveParts.contains { normalized.contains($0) }
    }

    func redact(_ entry: NativeDiagnosticEntry) -> NativeDiagnosticEntry {
        NativeDiagnosticEntry(id: entry.id, timestamp: entry.timestamp, level: entry.level,
            source: text(entry.source), event: text(entry.event), attributes: attributes(entry.attributes),
            error: entry.error.map(text), stack: entry.stack.map(text))
    }

    func attributes(_ values: [String: NativeDiagnosticValue]) -> [String: NativeDiagnosticValue] {
        var result: [String: NativeDiagnosticValue] = [:]
        for (key, value) in values { result[text(key)] = isSensitive(key) ? .string(Self.replacement) : redact(value) }
        return result
    }

    private func redact(_ value: NativeDiagnosticValue) -> NativeDiagnosticValue {
        switch value {
        case .string(let value): .string(text(value))
        case .object(let value): .object(attributes(value))
        case .array(let value): .array(value.map(redact))
        default: value
        }
    }

    func text(_ input: String) -> String {
        // Scrub every query value and URL fragment, including relative request
        // targets. Sensitive values are not restricted to known query key names.
        var value = replace(input, pattern: #"(?i)\b[a-z][a-z0-9+.-]*://[^\s<>\"']+"#) { match in
            var url = match
            if let scheme = url.range(of: "://") {
                let authorityEnd = url[scheme.upperBound...].firstIndex(where: { "/?#".contains($0) }) ?? url.endIndex
                if let at = url[scheme.upperBound..<authorityEnd].lastIndex(of: "@") {
                    url.replaceSubrange(scheme.upperBound...at, with: Self.replacement + "@")
                }
            }
            return url
        }
        value = replace(value, pattern: #"[?#][^\s<>\"']+"#) { _ in "?" + Self.replacement }
        // Header values can contain spaces, semicolons and multiple cookies.
        value = replace(value, pattern: #"(?im)\b(?:authorization|proxy-authorization|set-cookie|cookie)\s*[:=]\s*[^\r\n]+"#) { match in
            let separator = match.firstIndex(where: { $0 == ":" || $0 == "=" }) ?? match.endIndex
            return String(match[..<separator]) + ": " + Self.replacement
        }
        value = replace(value, pattern: #"(?i)\b(?:bearer|basic)\s+[a-z0-9+/_=.-]+"#) { _ in Self.replacement }
        // Handles JSON, HTTP-style attributes, URL-encoded key names and quoted
        // values with whitespace. Redaction also covers event, source and stack.
        value = redactAssignments(value)
        value = replace(value, pattern: #"\beyJ[a-zA-Z0-9_-]+\.[a-zA-Z0-9_-]+\.[a-zA-Z0-9_-]+\b"#) { _ in Self.replacement }
        return value
    }

    private func redactAssignments(_ input: String) -> String {
        // Match keys independently of values. Consuming a harmless enclosing
        // `message="password=..."` or `body={...}` would hide inner secret keys
        // from a single non-overlapping regular-expression replacement pass.
        guard let expression = try? NSRegularExpression(pattern:
            #"(?i)[\"']?([a-z0-9_%.-]+(?:[ \t]+[a-z0-9_%.-]+)?)[\"']?\s*[:=]\s*"#) else { return Self.replacement }
        var ranges: [NSRange] = []
        for match in expression.matches(in: input, range: NSRange(input.startIndex..., in: input)) {
            guard let keyRange = Range(match.range(at: 1), in: input), isSensitive(String(input[keyRange])),
                  let prefix = Range(match.range, in: input), prefix.upperBound < input.endIndex else { continue }
            let start = prefix.upperBound
            var end = start
            if input[start] == "\"" || input[start] == "'" {
                let quote = input[start]
                end = input.index(after: start)
                var escaped = false
                while end < input.endIndex {
                    let character = input[end]
                    end = input.index(after: end)
                    if !escaped, character == quote { break }
                    if !escaped, character == "\\" { escaped = true } else { escaped = false }
                }
            } else {
                // Free-form unquoted credentials may themselves contain spaces
                // or punctuation. Without a closing quote there is no reliable
                // value boundary, so discard the rest of this line.
                end = input[start...].firstIndex(where: \.isNewline) ?? input.endIndex
            }
            ranges.append(NSRange(start..<end, in: input))
        }
        var merged: [NSRange] = []
        for range in ranges.sorted(by: { $0.location < $1.location }) {
            if let previous = merged.last, NSMaxRange(previous) >= range.location {
                merged[merged.count - 1] = NSRange(location: previous.location, length: max(NSMaxRange(previous), NSMaxRange(range)) - previous.location)
            } else { merged.append(range) }
        }
        var output = input
        for range in merged.reversed() {
            if let value = Range(range, in: output) { output.replaceSubrange(value, with: Self.replacement) }
        }
        return output
    }

    private func replace(_ input: String, pattern: String, transform: (String) -> String) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return Self.replacement }
        var output = input
        let matches = expression.matches(in: input, range: NSRange(input.startIndex..., in: input))
        for match in matches.reversed() {
            guard let range = Range(match.range, in: output) else { continue }
            output.replaceSubrange(range, with: transform(String(output[range])))
        }
        return output
    }
}
