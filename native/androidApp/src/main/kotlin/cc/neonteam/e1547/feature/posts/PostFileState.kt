package cc.neonteam.e1547.feature.posts

import cc.neonteam.e1547.core.media.remoteMediaUrl
import e1547.api.ApiPost

/** Why a post tile shows an icon instead of its image, as the reference's post file icons. */
enum class PostFileState {
    DELETED,
    /** The file is withheld from a signed-out session. */
    LOCKED,
    HIDDEN,
    UNSUPPORTED;

    companion object {
        fun of(post: ApiPost, guest: Boolean): PostFileState? = when {
            post.deleted -> DELETED
            remoteMediaUrl(post.fileUrl) == null || remoteMediaUrl(post.sampleUrl ?: post.previewUrl) == null -> if (guest) LOCKED else HIDDEN
            post.fileExtension.equals("swf", ignoreCase = true) -> UNSUPPORTED
            else -> null
        }
    }
}
