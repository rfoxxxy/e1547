package cc.neonteam.e1547.core.logs

import java.net.URLDecoder
import java.nio.charset.StandardCharsets
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull

object DiagnosticRedactor {
    const val replacement = "[redacted]"
    private val sensitive = listOf("auth", "cookie", "credential", "key", "login", "password", "passwd", "secret", "session", "token")
    private val urls = Regex("(?i)\\b[a-z][a-z0-9+.-]*://[^\\s<>\"']+")
    private val query = Regex("[?#][^\\s<>\"']+")
    private val headers = Regex("(?im)\\b(?:authorization|proxy-authorization|set-cookie|cookie)\\s*[:=]\\s*[^\\r\\n]+")
    private val bearer = Regex("(?i)\\b(?:bearer|basic)\\s+[a-z0-9+/_=.-]+")
    private val keys = Regex("(?i)[\"']?([a-z0-9_%.-]+(?:[ \\t]+[a-z0-9_%.-]+)?)[\"']?\\s*[:=]\\s*")
    private val jwt = Regex("\\beyJ[a-zA-Z0-9_-]+\\.[a-zA-Z0-9_-]+\\.[a-zA-Z0-9_-]+\\b")
    fun isSensitive(key: String): Boolean {
        val decoded = runCatching { URLDecoder.decode(key, StandardCharsets.UTF_8.name()) }.getOrDefault(key)
        val normalized = decoded.lowercase().filter(Char::isLetterOrDigit)
        return sensitive.any(normalized::contains)
    }
    fun entry(entry: DiagnosticEntry): DiagnosticEntry = entry.copy(source = text(entry.source), event = text(entry.event),
        attributes = value(entry.attributes) as JsonObject,
        error = entry.error?.let { DiagnosticError(text(it.type), text(it.message)) }, stack = entry.stack.map(::text))

    fun value(element: JsonElement): JsonElement = when (element) {
        is JsonObject -> JsonObject(element.entries.associate { (key, item) -> text(key) to if (isSensitive(key)) JsonPrimitive(replacement) else value(item) })
        is JsonArray -> JsonArray(element.map(::value))
        is JsonPrimitive -> if (element.isString) JsonPrimitive(text(element.content))
            else if (element.doubleOrNull?.isFinite() == false) JsonPrimitive(element.content) else element
    }
    fun text(input: String): String {
        var result = urls.replace(input) { match ->
            val url = match.value; val start = url.indexOf("://") + 3
            val end = url.indexOfAny(charArrayOf('/', '?', '#'), start).takeIf { it >= 0 } ?: url.length
            val at = url.substring(start, end).lastIndexOf('@')
            if (at >= 0) url.replaceRange(start, start + at + 1, "$replacement@") else url
        }
        result = query.replace(result) { "?$replacement" }
        result = headers.replace(result) { it.value.substringBefore(':').substringBefore('=') + ": $replacement" }
        result = bearer.replace(result, replacement)
        result = assignments(result)
        return jwt.replace(result, replacement)
    }
    private fun assignments(input: String): String {
        val ranges = mutableListOf<IntRange>()
        // Only consume key prefixes, so harmless enclosing JSON/text cannot hide
        // a nested password assignment from the matcher.
        keys.findAll(input).forEach { match ->
            if (!isSensitive(match.groupValues[1])) return@forEach
            val start = match.range.last + 1
            if (start >= input.length) return@forEach
            var end = start
            if (input[start] == '"' || input[start] == '\'') {
                val quote = input[start]; var escaped = false; end++
                while (end < input.length) {
                    val character = input[end++]
                    if (!escaped && character == quote) break
                    escaped = !escaped && character == '\\'
                }
            } else {
                // Unquoted secrets can contain spaces or punctuation. Their
                // complete value is unknowable, so remove the rest of the line.
                while (end < input.length && input[end] != '\r' && input[end] != '\n') end++
            }
            if (end > start) ranges += start until end
        }
        val merged = mutableListOf<IntRange>()
        ranges.sortedBy { it.first }.forEach { range ->
            val previous = merged.lastOrNull()
            if (previous != null && previous.last + 1 >= range.first) merged[merged.lastIndex] = previous.first..maxOf(previous.last, range.last)
            else merged += range
        }
        val output = StringBuilder(input)
        merged.asReversed().forEach { output.replace(it.first, it.last + 1, replacement) }
        return output.toString()
    }
}
