package cc.neonteam.e1547.feature.markup

/** Native, immutable DText AST. Named collections retain the canonical wire shape. */
data class DTextNode(
    val type: String,
    val attributes: Map<String, String> = emptyMap(),
    val numbers: Map<String, Int> = emptyMap(),
    val flags: Map<String, Boolean> = emptyMap(),
    val collections: Map<String, List<DTextNode>> = emptyMap(),
) {
    val children: List<DTextNode> get() = collections["children"].orEmpty()
    val content: String get() = attributes["content"].orEmpty()
    fun toCanonicalJson(): String {
        val values = sortedMapOf("type" to quoteJson(type))
        attributes.forEach { (key, value) -> values[key] = quoteJson(value) }
        numbers.forEach { (key, value) -> values[key] = value.toString() }
        flags.forEach { (key, value) -> values[key] = value.toString() }
        collections.forEach { (key, value) -> values[key] = value.joinToString(",", "[", "]") { it.toCanonicalJson() } }
        return values.entries.joinToString(",", "{", "}") { quoteJson(it.key) + ":" + it.value }
    }
}

data class DTextDocument(val children: List<DTextNode>) {
    fun toCanonicalJson(): String = DTextNode("document", collections = mapOf("children" to children)).toCanonicalJson()
}

private fun quoteJson(value: String): String = buildString {
    append('"')
    value.forEach { char ->
        when (char) {
            '"' -> append("\\\"")
            '\\' -> append("\\\\")
            '\n' -> append("\\n")
            '\r' -> append("\\r")
            '\t' -> append("\\t")
            else -> if (char.code < 32) append("\\u" + char.code.toString(16).padStart(4, '0')) else append(char)
        }
    }
    append('"')
}
