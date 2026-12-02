package cc.neonteam.e1547.feature.pools

import cc.neonteam.e1547.feature.blacklist.BlacklistMatcher
import cc.neonteam.e1547.feature.posts.blacklistProjection
import e1547.api.ApiPool
import e1547.api.ApiPost
import kotlin.math.abs
import kotlin.math.roundToInt

sealed interface PoolCover {
    data object Empty : PoolCover
    data object Blocked : PoolCover
    data class Image(val post: ApiPost) : PoolCover
}

/** The reference's pool card cover: the pool's first post, fetched with hidden posts included. */
object PoolCovers {
    /** The reference's placeholder post ratios, picked per pool. */
    val ratios = listOf(0.8f, 1.1f, 0.75f, 1f, 0.9f, 1.3f)
    const val TILE_HEIGHT_FACTOR = 1.2f

    fun coverIds(pools: List<ApiPool>, known: Set<Long> = emptySet()): List<Long> =
        pools.mapNotNull { it.postIds.firstOrNull() }.distinct().filterNot { it in known }

    /** `status:any` keeps deleted and flagged covers, as the reference's hidden id lookup does. */
    fun query(ids: List<Long>): String = "id:${ids.joinToString(",")} status:any"

    fun cover(pool: ApiPool, posts: Map<Long, ApiPost>, rules: List<String>?): PoolCover {
        val post = pool.postIds.firstOrNull()?.let(posts::get) ?: return PoolCover.Empty
        if (rules == null) return PoolCover.Empty
        return if (BlacklistMatcher.denies(post.blacklistProjection(), rules)) PoolCover.Blocked else PoolCover.Image(post)
    }

    fun emptyRatio(pool: ApiPool): Float = ratios[(abs(pool.id) % ratios.size).toInt()]

    /** A staggered cover's width / height. */
    fun ratio(pool: ApiPool, cover: PoolCover): Float {
        val post = (cover as? PoolCover.Image)?.post
        if (post?.fileUrl == null || post.width <= 0 || post.height <= 0) return emptyRatio(pool)
        return (post.width.toFloat() / post.height).coerceIn(0.6f, 1.4f)
    }

    /** Half the post grid's columns, between two and eight. */
    fun columns(widthDp: Float, tileSize: Int): Int =
        ((widthDp / tileSize).roundToInt().coerceAtLeast(1) * 0.5f).roundToInt().coerceIn(2, 8)
}
