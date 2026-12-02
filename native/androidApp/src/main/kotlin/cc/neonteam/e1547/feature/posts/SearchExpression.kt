package cc.neonteam.e1547.feature.posts

/** Keeps groups and quoted values intact when structured filters edit top-level metatags. */
sealed interface SearchNode {
    fun render(): String
    data class Tag(val name: String, val value: String = "") : SearchNode {
        override fun render(): String = name + if (value.isEmpty()) "" else ":" + if (value.contains(' ')) "\"${value.replace("\"", "\\\"")}\"" else value
    }
    data class Group(val prefix: String, val children: List<SearchNode>) : SearchNode {
        override fun render() = "$prefix( ${children.joinToString(" ") { it.render() }} )"
    }
    data class Comment(val value: String) : SearchNode { override fun render() = "#$value" }
}

data class SearchExpression(val nodes: List<SearchNode>) {
    operator fun get(key: String): String? = nodes.filterIsInstance<SearchNode.Tag>().firstOrNull { it.name == key }?.value
    fun set(key: String, value: String?): SearchExpression {
        val existing = nodes.indexOfFirst { it is SearchNode.Tag && it.name == key }
        val result = nodes.toMutableList()
        if (existing >= 0) {
            if (value.isNullOrEmpty()) result.removeAt(existing) else result[existing] = SearchNode.Tag(key, value)
        } else if (value != null) result.add(SearchNode.Tag(key, value))
        return SearchExpression(result)
    }
    fun add(tag: String): SearchExpression = if (nodes.any { it.render() == tag }) this else copy(nodes = nodes + parse(tag).nodes)
    fun remove(tag: String) = copy(nodes = nodes.filterNot { it.render() == tag })
    override fun toString() = nodes.joinToString(" ") { it.render() }
    companion object { fun parse(text: String) = SearchExpression(Parser(text).parse()) }
}

private class Parser(private val text: String) {
    private var position = 0
    fun parse(group: Boolean = false): List<SearchNode> {
        val result = mutableListOf<SearchNode>()
        while (position < text.length) {
            while (position < text.length && text[position].isWhitespace()) position++
            if (position >= text.length || group && text[position] == ')') break
            if (text[position] == '#') { result += SearchNode.Comment(text.substring(++position)); position = text.length; break }
            val start = position
            while (position < text.length && text[position] in "~-" ) position++
            val prefix = text.substring(start, position).let { (if ('~' in it) "~" else "") + (if ('-' in it) "-" else "") }
            if (position + 1 < text.length && text[position] == '(' && text[position + 1].isWhitespace()) {
                position++
                val children = parse(group = true)
                if (position < text.length && text[position] == ')') {
                    position++
                    result += SearchNode.Group(prefix, children)
                    continue
                }
            }
            position = start
            val nameStart = position
            while (position < text.length && !text[position].isWhitespace() && text[position] != ':') position++
            val name = text.substring(nameStart, position)
            if (position < text.length && text[position] == ':') {
                position++
                val valueStart = position
                var value: String? = null
                if (position < text.length && text[position] == '"') {
                    position++
                    val buffer = StringBuilder()
                    while (position < text.length) {
                        val character = text[position++]
                        if (character == '"') { value = buffer.toString(); break }
                        if (character == '\\' && position < text.length && text[position] == '"') { buffer.append('"'); position++ }
                        else buffer.append(character)
                    }
                }
                if (value == null) {
                    position = valueStart
                    while (position < text.length && !text[position].isWhitespace()) position++
                    value = text.substring(valueStart, position)
                }
                result += SearchNode.Tag(name, value)
            } else result += SearchNode.Tag(name)
        }
        return result
    }
}

data class CursorToken(val start: Int, val end: Int, val prefix: String, val text: String)
object SearchCompletion {
    fun token(text: String, cursor: Int): CursorToken {
        val caret = cursor.coerceIn(0, text.length)
        var start = caret
        var end = caret
        while (start > 0 && !text[start - 1].isWhitespace()) start--
        while (end < text.length && !text[end].isWhitespace()) end++
        val raw = text.substring(start, end)
        val prefix = raw.takeWhile { it == '-' || it == '~' }
        return CursorToken(start, end, prefix, raw.drop(prefix.length))
    }
    fun replace(text: String, cursor: Int, suggestion: String, complete: Boolean = true): Pair<String, Int> {
        val token = token(text, cursor)
        val replacement = token.prefix + suggestion
        val suffix = if (complete && token.end == text.length) " " else ""
        return text.replaceRange(token.start, token.end, replacement + suffix) to (token.start + replacement.length + suffix.length)
    }
}
