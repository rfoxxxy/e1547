package cc.neonteam.e1547.feature.posts

import cc.neonteam.e1547.feature.blacklist.BlacklistMatcher
import cc.neonteam.e1547.feature.blacklist.BlacklistPost
import e1547.api.ApiPost
import e1547.api.ApiPostSummary
import kotlinx.serialization.Serializable

/** A POST route argument that opens [id] inside the gallery of [query]. */
@Serializable data class PostGalleryTarget(val id: Long, val query: String)

/** Swipeable galleries opened from a post: its children, or the posts recommended beside it. */
object RelatedGallery {
    /** e621's documented page maximum, also the reference's child page size. */
    const val PAGE_LIMIT = 320

    fun children(parentId: Long) = "parent:$parentId order:id"
    fun ids(ids: List<Long>) = "id:${ids.joinToString(",")}"

    /** The ids of a lone `id:a,b,...` query, in their given order; null for any other query. */
    fun orderedIds(query: String): List<Long>? {
        val term = query.trim().takeIf { ' ' !in it && it.startsWith("id:") && ',' in it } ?: return null
        return term.removePrefix("id:").split(',').map { it.toLongOrNull() ?: return null }
    }

    fun arrange(query: String, posts: List<ApiPost>): List<ApiPost> {
        val order = orderedIds(query) ?: return posts
        val table = posts.associateBy { it.id }
        return order.mapNotNull(table::get)
    }

    /** An id list is one request; known children that fit a page need no second one. */
    fun hasNext(query: String, rawCount: Int, knownChildren: Int): Boolean = when {
        orderedIds(query) != null || rawCount == 0 -> false
        query.startsWith("parent:") && knownChildren in 1..PAGE_LIMIT -> false
        else -> true
    }

    /** The gallery skips blacklisted posts like the grid does, but never the post that was opened. */
    fun visible(posts: List<ApiPost>, selectedId: Long, rules: List<String>): List<ApiPost> =
        posts.filter { it.id == selectedId || VisibilityOptions().deniers(it, rules).isEmpty() }
}

fun ApiPostSummary.blacklistProjection() = BlacklistPost(id, mapOf("" to tags), score, favoriteCount, favorited, rating,
    fileExtension, width, height, fileSize, uploaderId, uploaderName, poolIds, deleted)

object Recommendations {
    fun visible(posts: List<ApiPostSummary>, rules: List<String>): List<ApiPostSummary> =
        posts.filterNot { BlacklistMatcher.denies(it.blacklistProjection(), rules) }
}

/** The reference folds descriptions after 15 lines unless the fold would hide 4 lines or fewer. */
object DescriptionFold {
    const val LINES = 15
    const val TOLERANCE = 4
    fun overflows(content: Int, line: Int): Boolean = content > line * (LINES + TOLERANCE)
    fun height(content: Int, line: Int, expanded: Boolean): Int = if (!expanded && overflows(content, line)) line * LINES else content
}
