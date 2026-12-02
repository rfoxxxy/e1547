package cc.neonteam.e1547.feature.history

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.links.LinkParser
import cc.neonteam.e1547.core.media.imageRequest
import cc.neonteam.e1547.core.storage.HistorySummary
import cc.neonteam.e1547.feature.blacklist.BlacklistMatcher
import cc.neonteam.e1547.feature.posts.blacklistProjection
import coil3.compose.AsyncImage
import kotlinx.serialization.json.Json

/** Stored URLs are never loaded until current metadata passes the current account denylist. */
@Composable
internal fun HistoryThumbnail(row: HistorySummary, session: NativeSession?, rules: List<String>?) {
    val stored = remember(row.thumbnails) { runCatching { Json.decodeFromString<List<String>>(row.thumbnails) }.getOrDefault(emptyList()) }
    val urls by produceState<List<String>>(emptyList(), row.id, session?.generation, rules) {
        value = emptyList()
        if (session != null && rules != null && stored.isNotEmpty()) {
            val parsed = LinkParser.forIdentity(row.link, session.identity.host)
            val posts = when (parsed?.type) {
                "post" -> if (parsed.numericId != null) listOfNotNull(session.client.awaitPost(requireNotNull(parsed.numericId)).post)
                    else session.client.awaitPosts(1, 4, parsed.query.orEmpty()).posts
                "user" -> {
                    val user = session.client.awaitUser(parsed.id ?: parsed.numericId.toString()).user
                    user?.avatarId?.let { listOfNotNull(session.client.awaitPost(it).post) }.orEmpty()
                }
                else -> emptyList()
            }
            val allowed = posts.filterNot { BlacklistMatcher.denies(it.blacklistProjection(), rules) || it.deleted }
                .flatMap { listOfNotNull(it.sampleUrl, it.previewUrl) }.toSet()
            value = stored.filter { it in allowed }.take(4)
        }
    }
    if (session != null && urls.isNotEmpty()) {
        Column(Modifier.size(64.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            urls.chunked(2).forEach { part -> Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                part.forEach { url -> AsyncImage(imageRequest(LocalContext.current, session, url, 160), null,
                    modifier = Modifier.weight(1f).fillMaxHeight().clip(RoundedCornerShape(4.dp)), contentScale = ContentScale.Crop) }
            } }
        }
    }
}
