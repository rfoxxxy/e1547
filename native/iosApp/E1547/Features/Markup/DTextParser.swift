import Foundation

/// Independent Swift port of lib/markup/data/grammar.dart. No fixture or WebView dependency.
enum DTextParser {
    static func parse(_ text: String) -> DTextDocument {
        parse(text, shouldCancel: { false }) ?? DTextDocument(children: [])
    }

    /// Cancellation returns no result, never a truncated document.
    static func parse(_ text: String, shouldCancel: @escaping @Sendable () -> Bool) -> DTextDocument? {
        guard !shouldCancel() else { return nil }
        guard !text.utf16.contains(0) else { return DTextDocument(children: []) }
        let children: [DTextNode]
        do { children = try DTextScanner(text, shouldCancel: shouldCancel).blocks() }
        catch { children = [dtextLeaf("raw_block_text", text)] }
        guard !shouldCancel() else { return nil }
        var thumbnails = 0
        func cap(_ original: DTextNode) -> DTextNode {
            var node = original
            if node.type == "link", node.attributes["idType"] == "thumb" {
                if thumbnails >= 10 { node.attributes["idType"] = "post" }
                thumbnails += 1
            } else if node.type != "link" {
                node.collections = node.collections.mapValues { $0.map(cap) }
            }
            return node
        }
        return DTextDocument(children: children.map(cap))
    }
}

private enum InvalidDText: Error { case parse }
private func dtextLeaf(_ type: String, _ content: String) -> DTextNode {
    DTextNode(type: type, attributes: ["content": content])
}
private func dtextBranch(_ type: String, _ children: [DTextNode], key: String = "children", attributes: [String: String] = [:], numbers: [String: Int] = [:], flags: [String: Bool] = [:]) -> DTextNode {
    DTextNode(type: type, attributes: attributes, numbers: numbers, flags: flags, collections: [key: children])
}
private func dtextMerge(_ nodes: [DTextNode], trimBreaks: Bool = false) -> [DTextNode] {
    var result: [DTextNode] = []
    for node in nodes {
        if node.type == "text", let last = result.last, last.type == "text" {
            result[result.count - 1] = dtextLeaf("text", last.content + node.content)
        } else { result.append(node) }
    }
    if trimBreaks { while result.last?.type == "line_break" { result.removeLast() } }
    return result
}

private final class DTextScanner {
    let source: String
    let units: [UInt16]
    var position = 0
    var supDepth = 0
    var singleLine = 0
    var activeCloses: [String] = []
    let shouldCancel: @Sendable () -> Bool
    init(_ source: String, shouldCancel: @escaping @Sendable () -> Bool = { false }) {
        self.source = source; units = Array(source.utf16); self.shouldCancel = shouldCancel
    }
    var end: Bool { position >= units.count || shouldCancel() }
    func slice(_ start: Int, _ end: Int) -> String { String(decoding: units[start..<end], as: UTF16.self) }
    func isChar(_ chars: String, at: Int? = nil) -> Bool {
        let index = at ?? position
        return index < units.count && chars.utf16.contains(units[index])
    }
    func starts(_ value: String, at: Int? = nil) -> Bool {
        let index = at ?? position
        let literal = Array(value.utf16)
        guard index + literal.count <= units.count else { return false }
        return zip(units[index..<(index + literal.count)], literal).allSatisfy { left, right in
            let a = (65...90).contains(left) ? left + 32 : left
            let b = (65...90).contains(right) ? right + 32 : right
            return a == b
        }
    }
    func match(_ regex: NSRegularExpression, at: Int? = nil) -> DTextMatch? {
        let start = at ?? position
        guard start <= units.count,
              let result = regex.firstMatch(in: source, options: [.anchored, .withTransparentBounds, .withoutAnchoringBounds], range: NSRange(location: start, length: units.count - start)) else { return nil }
        return DTextMatch(source: source as NSString, result: result)
    }
    func newline(at: Int? = nil) -> Int {
        if starts("\r\n", at: at) { return 2 }
        if starts("\n", at: at) { return 1 }
        return 0
    }
    func skipNewlines() { while newline() > 0 { position += newline() } }
    func closing() -> String? { match(DTextRules.closeTag)?[1].lowercased() }
    func blockOpen(at: Int? = nil) -> Bool { match(DTextRules.blockTag, at: at) != nil }
    func listOrHeader(at: Int? = nil) -> Bool { match(DTextRules.header, at: at) != nil || match(DTextRules.listOpen, at: at) != nil }
    func lineStart() -> Bool { position == 0 || units[position - 1] == 10 }
    func nextLineBlock() -> Bool { newline() > 0 && (blockOpen(at: position + newline()) || listOrHeader(at: position + newline())) }
    func blank() -> Bool { newline() > 0 && newline(at: position + newline()) > 0 }
    func optionalNewline() {
        while !end && isChar(" \t") { position += 1 }
        if newline() > 0 {
            position += newline()
            while !end {
                let old = position
                while !end && isChar(" \t") { position += 1 }
                if position > old && newline() > 0 { position += newline() }
                else { position = old; break }
            }
        }
    }
    func blocks(until: Set<String> = []) throws -> [DTextNode] {
        var output: [DTextNode] = []
        while !end {
            skipNewlines()
            if end || closing().map(until.contains) == true { break }
            if !until.isEmpty {
                let tail = position
                while !end && isChar(" \t\r\n") { position += 1 }
                if end || closing().map(until.contains) == true { break }
                position = tail
            }
            let before = position
            output.append(try block())
            if position <= before { throw InvalidDText.parse }
        }
        return output
    }
    func block() throws -> DTextNode {
        if let open = match(DTextRules.header) {
            position = open.end
            singleLine += 1
            let children = inlineUntil { self.end || self.isChar("\r\n") || self.closing().map(DTextRules.blockCloses.contains) == true }
            singleLine -= 1
            return dtextBranch("header", dtextMerge(children), numbers: ["level": Int(open[1]) ?? 1])
        }
        if match(DTextRules.listOpen) != nil {
            var items: [DTextNode] = []
            while let open = match(DTextRules.listOpen) {
                let origin = position
                position = open.end
                let start = position
                while !end && !isChar("\r\n") {
                    if starts("[["), let close = find("]]", from: position + 2), !slice(position, close).contains("\n") {
                        position = close + 2; continue
                    }
                    if match(DTextRules.listStop) != nil { break }
                    position += 1
                }
                if position == start { position = origin; break }
                let children = DTextScanner(slice(start, position), shouldCancel: shouldCancel).allInline()
                items.append(dtextBranch("list_item", dtextMerge(children), numbers: ["depth": open[1].count]))
                let beforeNewline = position
                if newline() > 0 { position += newline() }
                if match(DTextRules.listOpen) == nil { position = beforeNewline; break }
            }
            if !items.isEmpty { return dtextBranch("list", items, key: "items") }
        }
        if starts("[code]"), let close = find("[/code]", from: position + 6) {
            var contentStart = position + 6
            while contentStart < close && isChar(" \t\r\n", at: contentStart) { contentStart += 1 }
            let content = slice(contentStart, close)
            position = close + 7
            return dtextLeaf("code_block", content)
        }
        if let open = match(DTextRules.containerOpen),
           !(open[1].lowercased() == "quote" && open[2].contains("\n")),
           !(open[1].lowercased().hasPrefix("spoiler") && open.value.contains("=")) {
            let tag = open[1].lowercased()
            position = open.end
            optionalNewline()
            let closes: Set<String> = tag.hasPrefix("spoiler") ? ["spoiler", "spoilers"] : [String(tag.split(separator: ",")[0])]
            activeCloses.append(contentsOf: closes)
            let children = try blocks(until: closes)
            activeCloses.removeLast(closes.count)
            if closing().map(closes.contains) == true, let close = match(DTextRules.closeTag) { position = close.end }
            if tag == "quote" || tag.hasPrefix("section") { while !end && isChar(" \t") { position += 1 } }
            if tag == "quote" { return dtextBranch("quote", children, attributes: open.value.contains("=") ? ["color": open[2]] : [:]) }
            if tag.hasPrefix("section") {
                return dtextBranch("section", children, attributes: open.value.contains("=") ? ["title": open[2]] : [:], flags: tag.contains(",expanded") ? ["expanded": true] : [:])
            }
            return dtextBranch("spoiler_block", children)
        }
        if starts("[table]") { return try table() }
        if starts("[ltable]"), let close = find("[/ltable]", from: position + 8) {
            let body = slice(position + 8, close).trimmingCharacters(in: .whitespacesAndNewlines)
            position = close + 9
            let children = body.isEmpty ? [] : ((try? DTextScanner(dtextSynthesizeTable(body), shouldCancel: shouldCancel).table().children) ?? [])
            return dtextBranch("ltable", children, attributes: body.isEmpty ? [:] : ["source": body])
        }
        if let close = closing(), ["code", "table"].contains(close), let found = match(DTextRules.closeTag) {
            position = found.end
            return dtextBranch("literal_html", [], attributes: ["prefix": found.value])
        }
        let children = inlineUntil { self.paragraphStop() }
        guard !children.isEmpty else { throw InvalidDText.parse }
        return dtextBranch("paragraph", dtextMerge(children, trimBreaks: true))
    }
    func paragraphStop() -> Bool {
        end || blank() || nextLineBlock() || (lineStart() && listOrHeader()) ||
            closing().map { ["code", "table"].contains($0) || activeCloses.contains($0) } == true || blockOpen()
    }
    func allInline() -> [DTextNode] { inlineUntil { self.end } }
    func inlineUntil(_ stop: () -> Bool) -> [DTextNode] {
        var output: [DTextNode] = []
        while !stop() { output.append(inline()) }
        return output
    }
    func inline() -> DTextNode {
        let start = position
        while !end && !inlineTrigger() { position += 1 }
        if position > start { return dtextLeaf("text", slice(start, position)) }
        if newline() > 0 { position += newline(); return DTextNode(type: "line_break") }
        if starts("\r") { position += 1; return dtextLeaf("text", " ") }
        if starts("\\`") { position += 2; return dtextLeaf("text", "`") }
        if starts("`") {
            var cursor = position + 1
            var content = ""
            var plainStart = cursor
            while cursor < units.count && !isChar("\n", at: cursor) {
                if starts("\\`", at: cursor) {
                    content += slice(plainStart, cursor) + "`"; cursor += 2; plainStart = cursor
                } else if isChar("`", at: cursor) {
                    content += slice(plainStart, cursor); position = cursor + 1
                    return dtextLeaf("inline_code", content)
                } else { cursor += 1 }
            }
        }
        if let prefix = match(DTextRules.http), let href = url(prefix.value) { return dtextLink("url", href, [dtextLeaf("text", href)]) }
        if let found = match(DTextRules.idLink), let kind = DTextRules.idKinds[found[1].lowercased()], let route = DTextRules.idRoutes[kind] {
            position = found.end
            let display = kind == "thumb" ? "post" : kind == "forum_post" ? "forum" : kind == "bur" ? "BUR" : kind.replacingOccurrences(of: "_", with: " ")
            return dtextLink("id_link", route + found[2], [dtextLeaf("text", "\(display) #\(found[2])")], attributes: ["idType": kind, "id": found[2]])
        }
        if let found = match(DTextRules.delimitedURL) {
            position = found.end
            return dtextLink("url", found[1], [dtextLeaf("text", found[1])])
        }
        if let found = match(DTextRules.postSearch) {
            position = found.end
            let parts = found[1].components(separatedBy: "|")
            let rawTag = parts[0]
            let tags = dtextASCIILower(rawTag)
            let title = parts.count > 1 ? parts.dropFirst().joined(separator: "|") : ""
            return dtextLink("post_search", "/posts?tags=" + dtextURIEscape(tags), [dtextLeaf("text", title.isEmpty ? rawTag : title)], attributes: ["tags": tags])
        }
        if let found = match(DTextRules.textileTitle) {
            let old = position
            position = found.end
            var href: String?
            if starts("[") {
                if let bracket = match(DTextRules.bracketURL) { position = bracket.end; href = bracket[1] }
            } else {
                let prefix = match(DTextRules.http)?.value ?? (starts("/") ? "/" : starts("#") ? "#" : nil)
                if let prefix { href = url(prefix) }
            }
            if let href {
                let title = DTextScanner(found[1], shouldCancel: shouldCancel)
                title.supDepth = supDepth; title.singleLine = singleLine
                return dtextLink("inline", href, title.allInline())
            }
            position = old
        }
        if let found = match(DTextRules.wiki) {
            let raw = found[1]
            let hasTitle = !found[2].isEmpty
            let title = found[3]
            if !(raw.isEmpty && !hasTitle) && !(hasTitle && (title.isEmpty || title.hasPrefix("|"))) {
                position = found.end
                let parts = raw.components(separatedBy: "#")
                let tag = parts[0]
                let anchor = parts.count > 1 ? parts.dropFirst().joined(separator: "#") : nil
                let normalizedTag = dtextASCIILower(tag.replacingOccurrences(of: " ", with: "_"))
                let normalizedAnchor = anchor.map { dtextASCIILower($0.replacingOccurrences(of: " ", with: "_")) }
                let href: String
                if tag.isEmpty, let normalizedAnchor { href = "#" + dtextURIEscape(normalizedAnchor) }
                else { href = "/wiki_pages/show_or_new?title=" + dtextURIEscape(normalizedTag, keepHash: true) + (normalizedAnchor.map { "#" + dtextURIEscape($0, keepHash: true) } ?? "") }
                return dtextLink("wiki", href, [dtextLeaf("text", hasTitle ? title : raw)], attributes: anchor.map { ["anchor": $0] } ?? [:])
            }
        }
        if let found = match(DTextRules.anchor) {
            position = found.end
            return DTextNode(type: "internal_anchor", attributes: ["name": found[1]])
        }
        if let found = match(DTextRules.inlineOpen), (found[1].lowercased() == "color") == found.value.contains("=") {
            let tag = found[1].lowercased()
            position = found.end
            let superscript = tag == "sup" || tag == "sub"
            let dropped = superscript && supDepth >= 3
            if superscript { supDepth += 1 }
            var body: [DTextNode] = []
            while !end && !starts("[/\(tag)]") && !nextLineBlock() && !blockOpen() && closing().map(DTextRules.blockCloses.contains) != true && !(lineStart() && listOrHeader()) && !(singleLine > 0 && isChar("\r\n")) {
                if blank() {
                    position += newline(); position += newline()
                    while !end && isChar(" \t\r\n") { position += 1 }
                } else { body.append(inline()) }
            }
            if starts("[/\(tag)]") { position += tag.utf16.count + 3 }
            if superscript { supDepth -= 1 }
            let type = dropped ? "fragment" : (DTextRules.inlineKinds[tag] ?? "fragment")
            let attributes = dropped ? ["wrapper": tag] : tag == "color" ? ["color": found[2]] : [:]
            return dtextBranch(type, dtextMerge(body), attributes: attributes)
        }
        position += 1
        return dtextLeaf("text", slice(start, position))
    }
    func inlineTrigger() -> Bool {
        if isChar("\n\r[`") { return true }
        if starts("\\`") { return true }
        if isChar("\"") && (starts("http", at: position + 1) || match(DTextRules.textileTitle) != nil) { return true }
        if isChar("<") && starts("http", at: position + 1) { return true }
        if starts("{{") || starts("http") { return true }
        return DTextRules.idStartUnits.contains(units[position] | 32) && match(DTextRules.idLink) != nil
    }
    func url(_ prefix: String) -> String? {
        let start = position
        var cursor = start + prefix.utf16.count
        let bodyStart = cursor
        while cursor < units.count && !isChar(" \t\n\r\u{b}\u{c}", at: cursor) { cursor += 1 }
        if cursor > bodyStart && isChar(",.;:!?')]}", at: cursor - 1) { cursor -= 1 }
        guard cursor > bodyStart else { return nil }
        position = cursor
        return slice(start, cursor)
    }
    func find(_ value: String, from: Int) -> Int? {
        let range = (source as NSString).range(of: value, options: .caseInsensitive, range: NSRange(location: from, length: units.count - from))
        return range.location == NSNotFound ? nil : range.location
    }
    func table() throws -> DTextNode {
        position += 7
        let children = try tableChildren("table")
        guard starts("[/table]") else { throw InvalidDText.parse }
        position += 8
        return dtextBranch("table", children)
    }
    func tableChildren(_ scope: String) throws -> [DTextNode] {
        var nodes: [DTextNode] = []
        var pending: [DTextNode] = []
        func flush() {
            if !pending.isEmpty { nodes.append(dtextBranch("table_row", pending, key: "cells")); pending.removeAll(keepingCapacity: true) }
        }
        while !end && !starts("[/\(scope)]") && !starts("[/table]") {
            while !end && isChar(" \t\r\n") { position += 1 }
            if end || starts("[/\(scope)]") || starts("[/table]") { break }
            if (scope == "table" || scope == "tbody") && starts("[thead]") {
                flush(); position += 7; let rows = try tableChildren("thead")
                if starts("[/thead]") { position += 8 }
                nodes.append(dtextBranch("table_head", rows, key: "rows"))
            } else if scope == "table" && starts("[tbody]") {
                flush(); position += 7; let rows = try tableChildren("tbody")
                if starts("[/tbody]") { position += 8 }
                nodes.append(dtextBranch("table_body", rows, key: "rows"))
            } else if scope != "tr" && starts("[tr]") {
                flush(); position += 4; let rows = try tableChildren("tr")
                if starts("[/tr]") { position += 5 } else if end { throw InvalidDText.parse }
                nodes.append(dtextBranch("table_row", rows.flatMap { $0.collections["cells"] ?? [] }, key: "cells"))
            } else if starts("[td]") || starts("[th]") {
                let old = position
                let tag = slice(position + 1, position + 3).lowercased()
                position += 4
                let children = inlineUntil { self.end || self.starts("[/\(tag)]") }
                if end { position = old + 1; continue }
                position += 5
                var trimmed = children
                while trimmed.last?.type == "line_break" { trimmed.removeLast() }
                pending.append(dtextBranch("table_cell", trimmed, attributes: ["cellType": tag]))
            } else if scope == "thead" || scope == "tbody" { break }
            else { position += 1 }
        }
        flush()
        return nodes
    }
}

private struct DTextMatch {
    let source: NSString
    let result: NSTextCheckingResult
    var end: Int { NSMaxRange(result.range) }
    var value: String { self[0] }
    subscript(_ group: Int) -> String {
        let range = result.range(at: group)
        return range.location == NSNotFound ? "" : source.substring(with: range)
    }
}
private enum DTextRules {
    // These are static grammar expressions, never user-provided patterns.
    static func regex(_ pattern: String) -> NSRegularExpression {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { preconditionFailure("Invalid DText grammar expression: \(pattern)") }
        return regex
    }
    static let header = regex(#"h([1-6])\.[ \t]*"#)
    static let listOpen = regex(#"(\*+) +"#)
    static let closeTag = regex(#"\[/([a-z]+)]"#)
    static let blockTag = regex(#"\[(?:quote(?:=[^]\n]*)?|section(?:,expanded)?(?:=[^]]*)?|code|table|ltable)]"#)
    static let containerOpen = regex(#"\[(quote|section(?:,expanded)?|spoilers?)(?:=([^]]*))?]"#)
    static let listStop = regex(#"\[/?(?:code|table|ltable|section|quote)]"#)
    static let blockCloses: Set<String> = ["code", "quote", "section", "spoiler", "spoilers", "table", "ltable", "thead", "tbody", "tr", "td", "th"]
    static let inlineOpen = regex(#"\[(b|i|s|u|sup|sub|spoiler|color)(?:=([^]\n]+))?]"#)
    static let inlineKinds = ["b": "bold", "i": "italic", "s": "strikeout", "u": "underline", "sup": "superscript", "sub": "subscript", "spoiler": "inline_spoiler", "color": "color"]
    static let http = regex(#"https?://"#)
    static let delimitedURL = regex(#"<(https?://[^ \t\n\r\x{b}\x{c}>]+)>"#)
    static let bracketURL = regex(#"\[([^]\n]+)]"#)
    static let textileTitle = regex(#""([^"\n]+)":"#)
    static let postSearch = regex(#"\{\{([^}\n]+)\}\}"#)
    static let wiki = regex(#"\[\[([^]|\n]*)(\|([^]\n]*))?]]"#)
    static let anchor = regex(#"\[#([a-zA-Z0-9_-]+)]"#)
    static let idKinds = ["post changes": "post_changes", "take down request": "takedown", "take down": "takedown", "takedown request": "takedown", "takedown": "takedown", "mod action": "mod_action", "post": "post", "thumb": "thumb", "flag": "flag", "note": "note", "forum": "forum_post", "topic": "topic", "comment": "comment", "pool": "pool", "user": "user", "artist": "artist", "ban": "ban", "bur": "bur", "alias": "alias", "implication": "implication", "record": "record", "wiki": "wiki", "set": "set", "blip": "blip", "ticket": "ticket"]
    static let idStartUnits = Set(idKinds.keys.compactMap { $0.utf16.first })
    static let idLink = regex(#"(?<![A-Za-z0-9_])("# + idKinds.keys.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern).joined(separator: "|") + #") #([0-9]+)"#)
    static let idRoutes = ["post": "/posts/", "thumb": "/posts/", "post_changes": "/post_versions?search[post_id]=", "flag": "/post_flags/", "note": "/notes/", "forum_post": "/forum_posts/", "topic": "/forum_topics/", "comment": "/comments/", "pool": "/pools/", "user": "/users/", "artist": "/artists/", "ban": "/bans/", "bur": "/bulk_update_requests/", "alias": "/tag_aliases/", "implication": "/tag_implications/", "mod_action": "/mod_actions/", "record": "/user_feedbacks/", "wiki": "/wiki_pages/", "set": "/post_sets/", "blip": "/blips/", "takedown": "/takedowns/", "ticket": "/tickets/"]
}
private func dtextLink(_ type: String, _ href: String, _ children: [DTextNode], attributes: [String: String] = [:]) -> DTextNode {
    dtextBranch("link", children, attributes: attributes.merging(["linkType": type, "href": href]) { _, new in new })
}
private func dtextASCIILower(_ value: String) -> String {
    String(decoding: value.utf16.map { (65...90).contains($0) ? $0 + 32 : $0 }, as: UTF16.self)
}
private func dtextURIEscape(_ value: String, keepHash: Bool = false) -> String {
    let hex = Array("0123456789ABCDEF".utf8)
    var bytes: [UInt8] = []
    for code in value.utf8 {
        if (48...57).contains(code) || (65...90).contains(code) || (97...122).contains(code) || [45, 95, 46, 126].contains(code) || (keepHash && code == 35) { bytes.append(code) }
        else { bytes.append(contentsOf: [37, hex[Int(code >> 4)], hex[Int(code & 15)]]) }
    }
    return String(decoding: bytes, as: UTF8.self)
}
private func dtextSynthesizeTable(_ source: String) -> String {
    var result = "[table]"
    for (index, line) in source.components(separatedBy: "\n").enumerated() {
        let units = Array(line.utf16)
        var columns: [String] = []
        var start = 0
        for i in units.indices where units[i] == 124 && (i == 0 || units[i - 1] != 92) {
            columns.append(String(decoding: units[start..<i], as: UTF16.self)); start = i + 1
        }
        columns.append(String(decoding: units[start...], as: UTF16.self))
        while columns.last == "" { columns.removeLast() }
        let tag = index == 0 ? "th" : "td"
        if index == 0 { result += "[thead]" }
        result += "[tr]" + columns.map { "[\(tag)]\($0)[/\(tag)]" }.joined() + "[/tr]"
        if index == 0 { result += "[/thead][tbody]" }
    }
    return result + "[/tbody][/table]"
}
