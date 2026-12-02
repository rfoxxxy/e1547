package cc.neonteam.e1547.feature.community

import cc.neonteam.e1547.core.media.remoteMediaUrl
import cc.neonteam.e1547.feature.blacklist.BlacklistMatcher
import cc.neonteam.e1547.feature.posts.blacklistProjection
import e1547.api.ApiPost
import e1547.api.ApiUser

sealed interface AvatarState {
    data object Loading : AvatarState
    data object None : AvatarState
    data class Image(val url: String) : AvatarState
}

/** Authors and avatar posts a screen has fetched; an id is settled once its batch answered. */
data class AvatarBook(
    val users: Map<Long, ApiUser> = emptyMap(), val settledUsers: Set<Long> = emptySet(),
    val posts: Map<Long, ApiPost> = emptyMap(), val settledPosts: Set<Long> = emptySet(),
) {
    fun withUsers(requested: List<Long>, found: List<ApiUser>) =
        copy(users = users + found.associateBy(ApiUser::id), settledUsers = settledUsers + requested)
    fun withPosts(requested: List<Long>, found: List<ApiPost>) =
        copy(posts = posts + found.associateBy(ApiPost::id), settledPosts = settledPosts + requested)
}

/** The reference's batched author avatars: one user lookup and one post lookup per loaded page. */
object CommunityAvatars {
    /** e621's documented page maximum, as in the other id lookups. */
    const val BATCH_LIMIT = 320

    fun missingUsers(creatorIds: List<Long>, known: Set<Long>): List<Long> = creatorIds.distinct().filterNot { it in known }

    /** The reference's `byIds` user lookup. */
    fun usersQuery(ids: List<Long>): Map<String, String> = mapOf("search[id]" to ids.joinToString(","))

    fun avatarIds(users: Collection<ApiUser>, known: Set<Long>): List<Long> = users.mapNotNull { it.avatarId }.distinct().filterNot { it in known }

    /** `status:any` keeps deleted and flagged avatar posts, as the reference's hidden id lookup does. */
    fun postsQuery(ids: List<Long>): String = "id:${ids.joinToString(",")} status:any"

    /** A server-cropped avatar lives beside the post's files; otherwise the post preview is the avatar. */
    fun url(user: ApiUser, post: ApiPost): String? {
        val reference = post.fileUrl ?: post.previewUrl
        return if (user.hasCroppedAvatar && reference != null && "/data/" in reference)
            reference.substringBefore("/data/") + "/data/avatars/${user.id}.jpg?t=${user.avatarId}" else post.previewUrl
    }

    /** Whether [post] may be shown as an avatar: as the profile avatar, never a blacklisted or deleted post. */
    fun shows(post: ApiPost, rules: List<String>): Boolean =
        !post.deleted && !BlacklistMatcher.denies(post.blacklistProjection(), rules)

    fun resolve(userId: Long, book: AvatarBook, rules: List<String>?): AvatarState {
        val user = book.users[userId] ?: return if (userId in book.settledUsers) AvatarState.None else AvatarState.Loading
        val avatarId = user.avatarId ?: return AvatarState.None
        val post = book.posts[avatarId] ?: return if (avatarId in book.settledPosts) AvatarState.None else AvatarState.Loading
        if (rules == null) return AvatarState.Loading
        if (!shows(post, rules)) return AvatarState.None
        return remoteMediaUrl(url(user, post))?.let(AvatarState::Image) ?: AvatarState.None
    }
}
