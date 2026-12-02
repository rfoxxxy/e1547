package cc.neonteam.e1547.feature.posts

import cc.neonteam.e1547.feature.blacklist.BlacklistPost
import cc.neonteam.e1547.feature.blacklist.BlacklistMatcher
import e1547.api.ApiPost

fun ApiPost.blacklistProjection() = BlacklistPost(id, tags, score, favoriteCount, favorited, rating,
    fileExtension, width, height, fileSize, uploaderId, uploaderName, poolIds, deleted)

fun ApiPost.hasConfirmedFavorite() = favoriteStateKnown && favorited

data class VisibilityOptions(val enabled: Boolean = true, val allowedRules: Set<String> = emptySet(), val allowedPosts: Set<Long> = emptySet()) {
    fun deniers(post: ApiPost, rules: List<String>): List<String> =
        if (!enabled || post.id in allowedPosts) emptyList() else BlacklistMatcher.deniers(post.blacklistProjection(), rules).filterNot { it in allowedRules }
}
