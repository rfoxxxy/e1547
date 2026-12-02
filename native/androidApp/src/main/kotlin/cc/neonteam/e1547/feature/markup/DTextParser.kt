package cc.neonteam.e1547.feature.markup

/** Recursive-descent port of lib/markup/data/grammar.dart; no renderer or fixture dependency. */
object DTextParser {
    fun parse(text: String): DTextDocument = parse(text) { false } ?: DTextDocument(emptyList())

    /** Background consumers can abandon work without publishing a partial document. */
    fun parse(text: String, shouldCancel: () -> Boolean): DTextDocument? {
        var index = 0
        while (index < text.length) {
            if (index and 4095 == 0 && shouldCancel()) return null
            val char = text[index++]
            if (char == '\u0000' || char.isLowSurrogate()) return DTextDocument(emptyList())
            if (char.isHighSurrogate() && (index >= text.length || !text[index++].isLowSurrogate())) return DTextDocument(emptyList())
        }
        val document = try { DTextDocument(Scanner(text, shouldCancel).blocks()) }
        catch (_: InvalidMarkup) { DTextDocument(listOf(leaf("raw_block_text", text))) }
        if (shouldCancel()) return null
        var thumbnails = 0
        fun cap(node: DTextNode): DTextNode {
            if (node.type == "link" && node.attributes["idType"] == "thumb") {
                return if (thumbnails++ >= 10) node.copy(attributes = node.attributes + ("idType" to "post")) else node
            }
            if (node.type == "link") return node
            return node.copy(collections = node.collections.mapValues { (_, children) -> children.map(::cap) })
        }
        return DTextDocument(document.children.map(::cap))
    }
}

private class InvalidMarkup : RuntimeException()
private fun leaf(type: String, content: String) = DTextNode(type, attributes = mapOf("content" to content))
private fun branch(type: String, children: List<DTextNode>, key: String = "children", attributes: Map<String, String> = emptyMap(), numbers: Map<String, Int> = emptyMap(), flags: Map<String, Boolean> = emptyMap()) =
    DTextNode(type, attributes, numbers, flags, mapOf(key to children))
private fun merge(nodes: List<DTextNode>, trimBreaks: Boolean = false): List<DTextNode> {
    val result = mutableListOf<DTextNode>()
    for (node in nodes) {
        if (node.type == "text" && result.lastOrNull()?.type == "text") {
            result[result.lastIndex] = leaf("text", result.last().content + node.content)
        } else result.add(node)
    }
    if (trimBreaks) while (result.lastOrNull()?.type == "line_break") result.removeAt(result.lastIndex)
    return result
}

private data class MarkupMatch(val start: Int, val end: Int, val value: String, val groupValues: List<String>) {
    val range: IntRange get() = start until end
}

private class Scanner(val source: String, val shouldCancel: () -> Boolean = { false }) {
    var position = 0
    var supDepth = 0
    var singleLine = 0
    val activeCloses = mutableListOf<String>()
    val end get() = position >= source.length || shouldCancel()
    fun starts(value: String, at: Int = position) = source.regionMatches(at, value, 0, value.length, ignoreCase = true)
    // Android ICU resets/copies matcher input when its region changes. Give it
    // the grammar token, not the entire document, on each scanner lookahead.
    // Bounds below are syntax delimiters, never a content-length limit.
    fun match(regex: Regex, at: Int = position): MarkupMatch? {
        if (at >= source.length) return null
        var limit: Int
        when (regex) {
            header -> {
                if (source[at].lowercaseChar() != 'h' || source.getOrNull(at + 1) !in '1'..'6' || source.getOrNull(at + 2) != '.') return null
                limit = at + 3
                while (limit < source.length && source[limit] in " \t") limit++
            }
            listOpen -> {
                if (source[at] != '*') return null
                limit = at
                while (limit < source.length && source[limit] == '*') limit++
                if (source.getOrNull(limit) != ' ') return null
                while (limit < source.length && source[limit] == ' ') limit++
            }
            idLink -> {
                if (at > 0 && (source[at - 1] in 'a'..'z' || source[at - 1] in 'A'..'Z' || source[at - 1] in '0'..'9' || source[at - 1] == '_')) return null
                val lead = idLeads[source[at].lowercaseChar()]?.firstOrNull { starts(it, at) && source.getOrNull(at + it.length) in '0'..'9' } ?: return null
                limit = at + lead.length
                while (limit < source.length && source[limit] in '0'..'9') limit++
            }
            http -> {
                limit = when { starts("https://", at) -> at + 8; starts("http://", at) -> at + 7; else -> return null }
            }
            textileTitle -> {
                if (source[at] != '"') return null
                limit = at + 1
                while (limit < source.length && source[limit] != '"' && source[limit] != '\n') limit++
                if (limit == at + 1 || source.getOrNull(limit) != '"' || source.getOrNull(limit + 1) != ':') return null
                limit += 2
            }
            postSearch -> {
                if (!starts("{{", at)) return null
                limit = at + 2
                while (limit < source.length && source[limit] != '}' && source[limit] != '\n') limit++
                if (!starts("}}", limit)) return null
                limit += 2
            }
            delimitedUrl -> {
                if (!starts("<http", at)) return null
                limit = at + 1
                while (limit < source.length && source[limit] !in " >\t\n\r\u000b\u000c") limit++
                if (source.getOrNull(limit) != '>') return null
                limit++
            }
            else -> {
                if (source[at] != '[') return null
                if (regex === closeTag && !starts("[/", at)) return null
                if (regex === wiki && !starts("[[", at)) return null
                if (regex === anchor && !starts("[#", at)) return null
                limit = source.indexOf(']', at + 1)
                if (limit < 0) return null
                limit++
                if (regex === wiki) {
                    if (source.getOrNull(limit) != ']') return null
                    limit++
                }
            }
        }
        val result = regex.matchAt(source.substring(at, limit), 0) ?: return null
        return MarkupMatch(at + result.range.first, at + result.range.last + 1, result.value, result.groupValues)
    }
    fun newline(at: Int = position): Int = when {
        starts("\r\n", at) -> 2
        starts("\n", at) -> 1
        else -> 0
    }
    fun skipNewlines() { while (newline() > 0) position += newline() }
    fun closing(): String? = match(closeTag)?.groupValues?.get(1)?.lowercase()
    fun blockOpen(at: Int = position): Boolean = match(blockTag, at) != null
    fun listOrHeader(at: Int = position) = match(header, at) != null || match(listOpen, at) != null
    fun lineStart() = position == 0 || source[position - 1] == '\n'
    fun nextLineBlock(): Boolean = newline() > 0 && (blockOpen(position + newline()) || listOrHeader(position + newline()))
    fun blank() = newline() > 0 && newline(position + newline()) > 0
    fun optionalNewline() {
        while (!end && source[position] in " \t") position++
        if (newline() > 0) {
            position += newline()
            while (!end) {
                val old = position
                while (!end && source[position] in " \t") position++
                if (position > old && newline() > 0) position += newline() else { position = old; break }
            }
        }
    }
    fun blocks(until: Set<String> = emptySet()): List<DTextNode> {
        val output = mutableListOf<DTextNode>()
        while (!end) {
            skipNewlines()
            if (end || closing() in until) break
            if (until.isNotEmpty()) {
                val tail = position
                while (!end && source[position] in " \t\r\n") position++
                if (end || closing() in until) break
                position = tail
            }
            val before = position
            output.add(block())
            if (position <= before) throw InvalidMarkup()
        }
        return output
    }
    fun block(): DTextNode {
        match(header)?.let { open ->
            position = open.range.last + 1
            singleLine++
            val children = inlineUntil { end || source[position] in "\r\n" || closing() in blockCloses }
            singleLine--
            return branch("header", merge(children), numbers = mapOf("level" to open.groupValues[1].toInt()))
        }
        if (match(listOpen) != null) {
            val items = mutableListOf<DTextNode>()
            while (true) {
                val open = match(listOpen) ?: break
                val origin = position
                position = open.range.last + 1
                val start = position
                while (!end && source[position] !in "\r\n") {
                    if (starts("[[")) {
                        val close = source.indexOf("]]", position + 2)
                        if (close >= 0 && !source.substring(position, close).contains('\n')) { position = close + 2; continue }
                    }
                    if (match(listStop) != null) break
                    position++
                }
                if (position == start) { position = origin; break }
                val children = Scanner(source.substring(start, position), shouldCancel).allInline()
                items.add(branch("list_item", merge(children), numbers = mapOf("depth" to open.groupValues[1].length)))
                val beforeNewline = position
                if (newline() > 0) position += newline()
                if (match(listOpen) == null) { position = beforeNewline; break }
            }
            if (items.isNotEmpty()) return branch("list", items, "items")
        }
        if (starts("[code]")) {
            val close = source.indexOf("[/code]", position + 6, ignoreCase = true)
            if (close >= 0) {
                val content = source.substring(position + 6, close).trimStart(' ', '\t', '\r', '\n')
                position = close + 7
                return leaf("code_block", content)
            }
        }
        match(containerOpen)?.takeIf { open ->
            val tag = open.groupValues[1].lowercase()
            !(tag == "quote" && open.groupValues[2].contains('\n')) &&
                !(tag.startsWith("spoiler") && open.value.contains('='))
        }?.let { open ->
            val tag = open.groupValues[1].lowercase()
            val attribute = open.groupValues[2]
            position = open.range.last + 1
            optionalNewline()
            val closes = if (tag == "spoiler" || tag == "spoilers") setOf("spoiler", "spoilers") else setOf(tag.substringBefore(','))
            activeCloses.addAll(closes)
            val children = blocks(closes)
            repeat(closes.size) { activeCloses.removeAt(activeCloses.lastIndex) }
            if (closing() in closes) position = requireNotNull(match(closeTag)).range.last + 1
            if (tag == "quote" || tag.startsWith("section")) while (!end && source[position] in " \t") position++
            return when {
                tag == "quote" -> branch("quote", children, attributes = if (open.value.contains('=')) mapOf("color" to attribute) else emptyMap())
                tag.startsWith("section") -> branch("section", children,
                    attributes = if (open.value.contains('=')) mapOf("title" to attribute) else emptyMap(),
                    flags = if (tag.contains(",expanded")) mapOf("expanded" to true) else emptyMap())
                else -> branch("spoiler_block", children)
            }
        }
        if (starts("[table]")) return table()
        if (starts("[ltable]")) {
            val close = source.indexOf("[/ltable]", position + 8, ignoreCase = true)
            if (close >= 0) {
                val body = source.substring(position + 8, close).trim()
                position = close + 9
                val children = if (body.isEmpty()) emptyList() else try { Scanner(synthesizeTable(body), shouldCancel).table().children } catch (_: InvalidMarkup) { emptyList() }
                return branch("ltable", children, attributes = if (body.isEmpty()) emptyMap() else mapOf("source" to body))
            }
        }
        if (closing() in setOf("code", "table")) {
            val close = requireNotNull(match(closeTag)); position = close.range.last + 1
            return branch("literal_html", emptyList(), attributes = mapOf("prefix" to close.value))
        }
        val children = inlineUntil { paragraphStop() }
        if (children.isEmpty()) throw InvalidMarkup()
        return branch("paragraph", merge(children, true))
    }
    fun paragraphStop() = end || blank() || nextLineBlock() || (lineStart() && listOrHeader()) ||
        closing() in setOf("code", "table") || closing() in activeCloses || blockOpen()
    fun allInline(): List<DTextNode> = inlineUntil { end }
    fun inlineUntil(stop: () -> Boolean): List<DTextNode> {
        val output = mutableListOf<DTextNode>()
        while (!stop()) output.add(inline())
        return output
    }
    fun inline(): DTextNode {
        val start = position
        while (!end && !inlineTrigger()) position++
        if (position > start) return leaf("text", source.substring(start, position))
        if (newline() > 0) { position += newline(); return DTextNode("line_break") }
        if (starts("\r")) { position++; return leaf("text", " ") }
        if (starts("\\`")) { position += 2; return leaf("text", "`") }
        if (starts("`")) {
            var cursor = position + 1
            val content = StringBuilder()
            while (cursor < source.length && source[cursor] != '\n') {
                if (source.startsWith("\\`", cursor)) { content.append('`'); cursor += 2 }
                else if (source[cursor] == '`') { position = cursor + 1; return leaf("inline_code", content.toString()) }
                else content.append(source[cursor++])
            }
        }
        match(http)?.let { prefix ->
            val href = url(prefix.value)
            if (href != null) return link("url", href, listOf(leaf("text", href)))
        }
        match(idLink)?.let { found ->
            position = found.range.last + 1
            val kind = idKinds.getValue(found.groupValues[1].lowercase())
            val id = found.groupValues[2]
            val display = when (kind) { "thumb" -> "post"; "forum_post" -> "forum"; "bur" -> "BUR"; else -> kind.replace('_', ' ') }
            return link("id_link", idRoutes.getValue(kind) + id, listOf(leaf("text", "$display #$id")), mapOf("idType" to kind, "id" to id))
        }
        match(delimitedUrl)?.let { found ->
            position = found.range.last + 1
            val href = found.groupValues[1]
            return link("url", href, listOf(leaf("text", href)))
        }
        match(postSearch)?.let { found ->
            position = found.range.last + 1
            val raw = found.groupValues[1]
            val tags = asciiLower(raw.substringBefore('|'))
            val title = raw.substringAfter('|', "").ifEmpty { raw.substringBefore('|') }
            return link("post_search", "/posts?tags=" + uriEscape(tags), listOf(leaf("text", title)), mapOf("tags" to tags))
        }
        match(textileTitle)?.let { found ->
            val old = position
            position = found.range.last + 1
            val href = if (starts("[")) {
                match(bracketUrl)?.let { position = it.range.last + 1; it.groupValues[1] }
            } else {
                val prefix = match(http)?.value ?: if (starts("/")) "/" else if (starts("#")) "#" else null
                prefix?.let { url(it) }
            }
            if (href != null) return link("inline", href, Scanner(found.groupValues[1], shouldCancel).also { it.supDepth = supDepth; it.singleLine = singleLine }.allInline())
            position = old
        }
        match(wiki)?.let { found ->
            val raw = found.groupValues[1]
            val hasTitle = found.groupValues[2].isNotEmpty()
            val title = found.groupValues[3]
            if (!(raw.isEmpty() && !hasTitle) && !(hasTitle && (title.isEmpty() || title.startsWith('|')))) {
                position = found.range.last + 1
                val tag = raw.substringBefore('#')
                val anchor = if (raw.contains('#')) raw.substringAfter('#') else null
                val display = if (hasTitle) title else raw
                val normalizedTag = asciiLower(tag.replace(' ', '_'))
                val normalizedAnchor = anchor?.let { asciiLower(it.replace(' ', '_')) }
                val href = if (tag.isEmpty() && anchor != null) "#" + uriEscape(requireNotNull(normalizedAnchor))
                else "/wiki_pages/show_or_new?title=" + uriEscape(normalizedTag, true) + (normalizedAnchor?.let { "#" + uriEscape(it, true) } ?: "")
                return link("wiki", href, listOf(leaf("text", display)), anchor?.let { mapOf("anchor" to it) } ?: emptyMap())
            }
        }
        match(anchor)?.let { found ->
            position = found.range.last + 1
            return DTextNode("internal_anchor", mapOf("name" to found.groupValues[1]))
        }
        match(inlineOpen)?.takeIf { found ->
            (found.groupValues[1].equals("color", true)) == found.value.contains('=')
        }?.let { found ->
            val tag = found.groupValues[1].lowercase()
            position = found.range.last + 1
            val superscript = tag == "sup" || tag == "sub"
            val dropped = superscript && supDepth >= 3
            if (superscript) supDepth++
            val body = mutableListOf<DTextNode>()
            while (!end && !starts("[/$tag]") && !nextLineBlock() && !blockOpen() && closing() !in blockCloses &&
                !(lineStart() && listOrHeader()) && !(singleLine > 0 && source[position] in "\r\n")) {
                if (blank()) { position += newline(); position += newline(); while (!end && source[position] in " \t\r\n") position++ }
                else body.add(inline())
            }
            if (starts("[/$tag]")) position += tag.length + 3
            if (superscript) supDepth--
            val type = if (dropped) "fragment" else inlineKinds.getValue(tag)
            val attributes = when { dropped -> mapOf("wrapper" to tag); tag == "color" -> mapOf("color" to found.groupValues[2]); else -> emptyMap() }
            return branch(type, merge(body), attributes = attributes)
        }
        position++
        return leaf("text", source.substring(start, position))
    }
    fun inlineTrigger(): Boolean {
        val char = source[position]
        if (char in "\n\r[`") return true
        if (char == '\\' && starts("\\`")) return true
        if (char == '"' && (starts("http", position + 1) || match(textileTitle) != null)) return true
        if (char == '<' && starts("http", position + 1)) return true
        if (char == '{' && starts("{{")) return true
        if ((char == 'h' || char == 'H') && starts("http")) return true
        return char.lowercaseChar() in idStartChars && match(idLink) != null
    }
    fun url(prefix: String): String? {
        val start = position
        var cursor = start + prefix.length
        val bodyStart = cursor
        while (cursor < source.length && source[cursor] !in " \t\n\r\u000b\u000c") cursor++
        if (cursor > bodyStart && source[cursor - 1] in ",.;:!?')]}") cursor--
        if (cursor <= bodyStart) return null
        position = cursor
        return source.substring(start, cursor)
    }
    fun table(): DTextNode {
        position += 7
        val children = tableChildren("table")
        if (!starts("[/table]")) throw InvalidMarkup()
        position += 8
        return branch("table", children)
    }
    fun tableChildren(scope: String): List<DTextNode> {
        val nodes = mutableListOf<DTextNode>()
        val pending = mutableListOf<DTextNode>()
        fun flush() { if (pending.isNotEmpty()) { nodes.add(branch("table_row", pending.toList(), "cells")); pending.clear() } }
        while (!end && !starts("[/$scope]") && !starts("[/table]")) {
            while (!end && source[position] in " \t\r\n") position++
            if (end || starts("[/$scope]") || starts("[/table]")) break
            when {
                (scope == "table" || scope == "tbody") && starts("[thead]") -> {
                    flush(); position += 7; val rows = tableChildren("thead")
                    if (starts("[/thead]")) position += 8
                    nodes.add(branch("table_head", rows, "rows"))
                }
                scope == "table" && starts("[tbody]") -> {
                    flush(); position += 7; val rows = tableChildren("tbody")
                    if (starts("[/tbody]")) position += 8
                    nodes.add(branch("table_body", rows, "rows"))
                }
                scope != "tr" && starts("[tr]") -> {
                    flush(); position += 4; val rows = tableChildren("tr")
                    if (starts("[/tr]")) position += 5 else if (end) throw InvalidMarkup()
                    nodes.add(branch("table_row", rows.flatMap { it.collections["cells"].orEmpty() }, "cells"))
                }
                starts("[td]") || starts("[th]") -> {
                    val old = position; val tag = source.substring(position + 1, position + 3).lowercase(); position += 4
                    val children = inlineUntil { end || starts("[/$tag]") }
                    if (end) { position = old + 1; continue }
                    position += 5
                    pending.add(branch("table_cell", children.dropLastWhile { it.type == "line_break" }, attributes = mapOf("cellType" to tag)))
                }
                scope == "thead" || scope == "tbody" -> break
                else -> position++
            }
        }
        flush()
        return nodes
    }
}

private val header = Regex("h([1-6])\\.[ \\t]*", RegexOption.IGNORE_CASE)
private val listOpen = Regex("(\\*+) +")
private val closeTag = Regex("\\[/([a-z]+)]", RegexOption.IGNORE_CASE)
private val blockTag = Regex("\\[(?:quote(?:=[^]\\n]*)?|section(?:,expanded)?(?:=[^]]*)?|code|table|ltable)]", RegexOption.IGNORE_CASE)
private val containerOpen = Regex("\\[(quote|section(?:,expanded)?|spoilers?)(?:=([^]]*))?]", RegexOption.IGNORE_CASE)
private val listStop = Regex("\\[/?(?:code|table|ltable|section|quote)]", RegexOption.IGNORE_CASE)
private val blockCloses = setOf("code", "quote", "section", "spoiler", "spoilers", "table", "ltable", "thead", "tbody", "tr", "td", "th")
private val inlineOpen = Regex("\\[(b|i|s|u|sup|sub|spoiler|color)(?:=([^]\\n]+))?]", RegexOption.IGNORE_CASE)
private val inlineKinds = mapOf("b" to "bold", "i" to "italic", "s" to "strikeout", "u" to "underline", "sup" to "superscript", "sub" to "subscript", "spoiler" to "inline_spoiler", "color" to "color")
private val http = Regex("https?://", RegexOption.IGNORE_CASE)
private val delimitedUrl = Regex("<(https?://[^ \\t\\n\\r\\u000b\\u000c>]+)>", RegexOption.IGNORE_CASE)
private val bracketUrl = Regex("\\[([^]\\n]+)]")
private val textileTitle = Regex("\"([^\"\\n]+)\":")
private val postSearch = Regex("\\{\\{([^}\\n]+)\\}\\}")
private val wiki = Regex("\\[\\[([^]|\\n]*)(\\|([^]\\n]*))?]]")
private val anchor = Regex("\\[#([a-zA-Z0-9_-]+)]")
private val idKinds = mapOf("post changes" to "post_changes", "take down request" to "takedown", "take down" to "takedown", "takedown request" to "takedown", "takedown" to "takedown", "mod action" to "mod_action", "post" to "post", "thumb" to "thumb", "flag" to "flag", "note" to "note", "forum" to "forum_post", "topic" to "topic", "comment" to "comment", "pool" to "pool", "user" to "user", "artist" to "artist", "ban" to "ban", "bur" to "bur", "alias" to "alias", "implication" to "implication", "record" to "record", "wiki" to "wiki", "set" to "set", "blip" to "blip", "ticket" to "ticket")
private val idLeads = idKinds.keys.map { "$it #" }.groupBy { it.first() }
private val idStartChars = idKinds.keys.map { it.first() }.toSet()
private val idLink = Regex("(?<![A-Za-z0-9_])(" + idKinds.keys.sortedByDescending { it.length }.joinToString("|") { Regex.escape(it) } + ") #([0-9]+)", RegexOption.IGNORE_CASE)
private val idRoutes = mapOf("post" to "/posts/", "thumb" to "/posts/", "post_changes" to "/post_versions?search[post_id]=", "flag" to "/post_flags/", "note" to "/notes/", "forum_post" to "/forum_posts/", "topic" to "/forum_topics/", "comment" to "/comments/", "pool" to "/pools/", "user" to "/users/", "artist" to "/artists/", "ban" to "/bans/", "bur" to "/bulk_update_requests/", "alias" to "/tag_aliases/", "implication" to "/tag_implications/", "mod_action" to "/mod_actions/", "record" to "/user_feedbacks/", "wiki" to "/wiki_pages/", "set" to "/post_sets/", "blip" to "/blips/", "takedown" to "/takedowns/", "ticket" to "/tickets/")
private fun link(type: String, href: String, children: List<DTextNode>, attributes: Map<String, String> = emptyMap()) = branch("link", children, attributes = attributes + mapOf("linkType" to type, "href" to href))
private fun asciiLower(value: String) = value.map { if (it in 'A'..'Z') it.lowercaseChar() else it }.joinToString("")
private fun uriEscape(value: String, keepHash: Boolean = false): String = buildString {
    for (byte in value.toByteArray(Charsets.UTF_8)) {
        val code = byte.toInt() and 255
        if (code in 48..57 || code in 65..90 || code in 97..122 || code.toChar() in "-_.~" || (keepHash && code == 35)) append(code.toChar())
        else append("%" + code.toString(16).uppercase().padStart(2, '0'))
    }
}
private fun synthesizeTable(source: String): String = buildString {
    append("[table]")
    source.split('\n').forEachIndexed { index, line ->
        val columns = mutableListOf<String>(); var start = 0
        for (i in line.indices) if (line[i] == '|' && (i == 0 || line[i - 1] != '\\')) { columns.add(line.substring(start, i)); start = i + 1 }
        columns.add(line.substring(start)); while (columns.lastOrNull() == "") columns.removeAt(columns.lastIndex)
        val tag = if (index == 0) "th" else "td"
        if (index == 0) append("[thead]")
        append("[tr]"); columns.forEach { append("[$tag]$it[/$tag]") }; append("[/tr]")
        if (index == 0) append("[/thead][tbody]")
    }
    append("[/tbody][/table]")
}
