package cc.neonteam.e1547.feature.blacklist

import java.util.Locale
import java.util.concurrent.atomic.AtomicInteger

/** Native visibility projection. Favorites bypass belongs to the favorites screen, never this matcher. */
data class BlacklistPost(
    val id: Long, val tags: Map<String, List<String>>, val score: Int, val favoriteCount: Int,
    val favorited: Boolean, val rating: String, val extension: String, val width: Int, val height: Int,
    val fileSize: Long, val uploaderId: Long, val uploaderName: String?, val pools: List<Long>, val deleted: Boolean,
)

object BlacklistMatcher {
    /** A rule line split into terms once; matching a post then only evaluates the terms. */
    private class Rule(val line: String, val required: List<(PostTags) -> Boolean>, val optional: List<(PostTags) -> Boolean>) {
        fun matches(post: PostTags) = required.all { it(post) } && (optional.isEmpty() || optional.any { it(post) })
    }

    /** One post's tags, flattened at most once per match call. */
    private class PostTags(val post: BlacklistPost) {
        val all: Set<String> by lazy(LazyThreadSafetyMode.NONE) { post.tags.values.flatMapTo(HashSet()) { it } }
    }

    /** Parses per distinct rule text; tests read it to prove that a text is parsed once. */
    internal val parses = AtomicInteger()
    private val parsed = object : LinkedHashMap<List<String>, List<Rule>>(8, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<List<String>, List<Rule>>) = size > 8
    }
    @Volatile private var last: Pair<List<String>, List<Rule>>? = null

    fun deniers(post: BlacklistPost, rules: List<String>): List<String> {
        val compiled = compile(rules)
        if (compiled.isEmpty()) return emptyList()
        val tags = PostTags(post)
        return compiled.mapNotNull { rule -> rule.line.takeIf { rule.matches(tags) } }
    }
    fun denies(post: BlacklistPost, rules: List<String>): Boolean {
        val compiled = compile(rules)
        if (compiled.isEmpty()) return false
        val tags = PostTags(post)
        return compiled.any { it.matches(tags) }
    }

    /** Callers pass the same list for every post; an equal list from a later emission is the same text. */
    private fun compile(rules: List<String>): List<Rule> {
        last?.let { (key, value) -> if (key === rules) return value }
        val key = rules.toList()
        val value = synchronized(parsed) {
            parsed.getOrPut(key) { parses.incrementAndGet(); key.mapNotNull(::parse) }
        }
        last = rules to value
        return value
    }

    private fun parse(raw: String): Rule? {
        val line = raw.trim().lowercase(Locale.ROOT).replace(COMMENT, "").trim()
        if (line.isEmpty() || line.startsWith('#')) return null
        val required = mutableListOf<(PostTags) -> Boolean>()
        val optional = mutableListOf<(PostTags) -> Boolean>()
        for (token in line.split(' ').filter(String::isNotEmpty)) {
            val prefix = token.takeWhile { it == '~' || it == '-' }
            val tag = token.drop(prefix.length)
            if (tag.isEmpty()) continue
            val term = term(tag)
            val test: (PostTags) -> Boolean = if ('-' in prefix) { post -> !term(post) } else term
            if ('~' in prefix) optional += test else required += test
        }
        return Rule(line, required, optional)
    }

    private fun term(tag: String): (PostTags) -> Boolean {
        if (':' in tag) {
            val key = tag.substringBefore(':')
            // Reference semantics intentionally use only the first value segment.
            val value = tag.substringAfter(':').substringBefore(':')
            when (key) {
                "id" -> { val id = value.toLongOrNull(); return { it.post.id == id } }
                "rating" -> return { val rating = it.post.rating
                    rating == value || value == when (rating) { "s" -> "safe"; "q" -> "questionable"; "e" -> "explicit"; else -> rating } }
                "type" -> return { it.post.extension.equals(value, true) }
                "width" -> { val range = NumberRange.compile(value); return { range(it.post.width.toLong()) } }
                "height" -> { val range = NumberRange.compile(value); return { range(it.post.height.toLong()) } }
                "filesize" -> { val range = NumberRange.compile(sizeToBytes(value)); return { range(it.post.fileSize) } }
                "score" -> { val range = NumberRange.compile(value); return { range(it.post.score.toLong()) } }
                "favcount" -> { val range = NumberRange.compile(value); return { range(it.post.favoriteCount.toLong()) } }
                "fav" -> return { it.post.favorited }
                "status" -> { val deleted = value == "deleted"; return { deleted && it.post.deleted } }
                "uploader", "user" -> return if (value.startsWith('!')) { val id = value.drop(1).toLongOrNull(); { it.post.uploaderId == id } }
                    else { { it.post.uploaderName?.lowercase(Locale.ROOT) == value } }
                "userid" -> { val range = NumberRange.compile(value); return { range(it.post.uploaderId) } }
                "username" -> return { it.post.uploaderName?.lowercase(Locale.ROOT) == value }
                "pool" -> { val pool = value.toLongOrNull(); return { pool in it.post.pools } }
                "tagcount" -> { val range = NumberRange.compile(value); return { range(it.post.tags.values.sumOf { tags -> tags.size }.toLong()) } }
            }
        }
        if ('*' in tag) {
            val pattern = Regex("^" + tag.split('*').joinToString(".*") { Regex.escape(it) } + "$")
            return { post -> post.all.any(pattern::matches) }
        }
        return { post -> tag in post.all }
    }
    private val COMMENT = Regex(" #.*$")
    private val SIZE = Regex("(\\d+(?:\\.\\d+)?)\\s*(kb|mb|b)", RegexOption.IGNORE_CASE)
    private fun sizeToBytes(value: String) = SIZE.replace(value) {
        val factor = when (it.groupValues[2].lowercase(Locale.ROOT)) { "kb" -> 1024; "mb" -> 1048576; else -> 1 }
        (it.groupValues[1].toDouble() * factor).toLong().toString()
    }
}

object NumberRange {
    private val comparison = Regex("^(>=|=>|<=|=<|>|<)\\s*(-?\\d+)$")
    private val range = Regex("^(-?\\d+)?\\.\\.(-?\\d+)?$")
    fun canonical(expression: String): String? {
        val source = expression.trim()
        comparison.matchEntire(source)?.let {
            val value = it.groupValues[2].toLongOrNull() ?: return null
            return (when (it.groupValues[1]) { "=>" -> ">="; "=<" -> "<="; else -> it.groupValues[1] }) + value
        }
        range.matchEntire(source)?.let {
            val lower = it.groupValues[1].toLongOrNull()
            val upper = it.groupValues[2].toLongOrNull()
            if (lower == null && upper == null || lower != null && upper != null && lower > upper) return null
            return when { lower == null -> "<=$upper"; upper == null -> ">=$lower"; else -> "$lower..$upper" }
        }
        return source.takeIf { it.matches(Regex("-?\\d+")) }?.toLongOrNull()?.toString()
    }
    fun matches(expression: String, value: Long): Boolean = compile(expression)(value)
    /** The expression parsed once into a predicate, for matching many values. */
    fun compile(expression: String): (Long) -> Boolean {
        comparison.matchEntire(expression)?.let {
            val bound = it.groupValues[2].toLongOrNull() ?: return { false }
            return when (it.groupValues[1]) { ">=" , "=>" -> { value -> value >= bound }; "<=", "=<" -> { value -> value <= bound }
                ">" -> { value -> value > bound }; else -> { value -> value < bound } }
        }
        range.matchEntire(expression)?.let {
            val lower = it.groupValues[1].toLongOrNull()
            val upper = it.groupValues[2].toLongOrNull()
            if (lower == null && upper == null || lower != null && upper != null && lower > upper) return { false }
            return { value -> (lower == null || value >= lower) && (upper == null || value <= upper) }
        }
        val exact = expression.toLongOrNull()
        return { value -> exact == value }
    }
}
