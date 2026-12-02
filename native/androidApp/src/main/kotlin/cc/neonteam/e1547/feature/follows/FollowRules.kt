package cc.neonteam.e1547.feature.follows

import cc.neonteam.e1547.core.storage.SavedExpressionRecord
import cc.neonteam.e1547.core.storage.SavedExpressionType
import e1547.api.ApiPost
import java.util.Locale

object FollowRules {
    const val HOUR = 3_600_000L
    fun isSingle(expression: String) = ' ' !in expression && ':' !in expression
    fun due(record: SavedExpressionRecord, now: Long) = record.updatedAt == null ||
        record.type != SavedExpressionType.BOOKMARK && now - record.updatedAt > HOUR
    fun matches(post: ApiPost, expression: String): Boolean {
        val pattern = expression.lowercase(Locale.ROOT)
        val tags = post.tags.values.flatten()
        if ('*' !in pattern) return tags.any { it.lowercase(Locale.ROOT) == pattern }
        val regex = Regex("^" + pattern.split('*').joinToString(".*", transform = Regex::escape) + "$")
        return tags.any { regex.matches(it.lowercase(Locale.ROOT)) }
    }
    fun timelineGroups(records: List<SavedExpressionRecord>): List<List<String>> {
        val tags = records.filter { it.type != SavedExpressionType.BOOKMARK && isSingle(it.expression) }.map { it.expression }
        if (tags.isEmpty()) return emptyList()
        val count = (tags.size + 39) / 40
        return tags.chunked((tags.size + count - 1) / count)
    }
    fun complete(record: SavedExpressionRecord, posts: List<ApiPost>, rawCount: Int, limit: Int) =
        posts.size >= 5 || posts.any { it.id == record.latest } || rawCount < limit

    fun merge(record: SavedExpressionRecord, posts: List<ApiPost>, now: Long, visited: Boolean = false): SavedExpressionRecord {
        val sorted = posts.distinctBy { it.id }.sortedByDescending { it.id }
        val newest = sorted.firstOrNull()
        val oldLatest = record.latest
        val advances = newest != null && (oldLatest == null || newest.id >= oldLatest)
        val unseen = when {
            visited -> 0
            newest == null -> record.unseen
            oldLatest == null -> 0
            else -> record.unseen + sorted.count { it.id > oldLatest }
        }
        return record.copy(
            latest = if (advances) newest!!.id else oldLatest,
            unseen = unseen,
            thumbnail = if (advances) sorted.firstNotNullOfOrNull { it.sampleUrl ?: it.previewUrl } ?: record.thumbnail else record.thumbnail,
            updatedAt = if (record.updatedAt == null || now - record.updatedAt > 600_000) now else record.updatedAt,
        )
    }
}
