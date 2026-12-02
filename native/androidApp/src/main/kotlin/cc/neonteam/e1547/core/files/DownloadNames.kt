package cc.neonteam.e1547.core.files

import cc.neonteam.e1547.feature.tags.ArtistTags
import e1547.api.ApiPost

object DownloadNames {
    fun forPost(post: ApiPost): String {
        val file = "${post.id}.${post.fileExtension}"
        val artists = ArtistTags.filter(post.tags["artist"].orEmpty())
        if (artists.isEmpty()) return file
        return (artists.joinToString(", ") + " - " + file).takeIf { it.toByteArray(Charsets.UTF_8).size <= 255 } ?: file
    }
    private val reserved = Regex("[\\\\/:*?\"<>|\\x00-\\x1F]")
    /** App-owned paths use task IDs. A provider display name must never be interpreted as a path. */
    fun displayName(name: String): String {
        require(name.isNotBlank() && name != "." && name != "..")
        return name.replace(reserved, "_")
    }
}
