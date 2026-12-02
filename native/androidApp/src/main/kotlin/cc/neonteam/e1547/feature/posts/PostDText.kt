package cc.neonteam.e1547.feature.posts

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.api.NativeSession
import cc.neonteam.e1547.core.api.awaitPost
import cc.neonteam.e1547.core.media.imageRequest
import cc.neonteam.e1547.core.media.remoteMediaUrl
import cc.neonteam.e1547.feature.blacklist.BlacklistMatcher
import cc.neonteam.e1547.feature.markup.DTextView
import coil3.compose.AsyncImage
import e1547.api.ApiPost

/** Metadata may load first; media is never requested until account visibility rules are available. */
@Composable
fun PostDText(text: String, session: NativeSession, rules: List<String>?, onOpenLink: (String) -> Unit, modifier: Modifier = Modifier) {
    DTextView(text, onOpenLink, modifier, thumbnailContent = { reference ->
        val id = reference.id.toLongOrNull()
        val post by produceState<ApiPost?>(null, session.generation, id) {
            if (id != null) value = session.client.awaitPost(id).post
        }
        val item = post
        when {
            item == null || rules == null -> Text(stringResource(R.string.posts_post_title, id ?: 0), Modifier.padding(8.dp))
            BlacklistMatcher.denies(item.blacklistProjection(), rules) -> Text(stringResource(R.string.posts_hidden), Modifier.padding(8.dp))
            item.deleted || remoteMediaUrl(item.previewUrl) == null -> Text(stringResource(if (item.deleted) R.string.posts_deleted else R.string.posts_unavailable), Modifier.padding(8.dp))
            else -> {
                val width = with(LocalDensity.current) { 160.dp.roundToPx() }
                AsyncImage(imageRequest(LocalContext.current, session, item.previewUrl, width), stringResource(R.string.posts_open, item.id),
                    contentScale = ContentScale.Fit, modifier = Modifier.size(160.dp, 120.dp).clickable { onOpenLink(reference.href) })
            }
        }
    })
}
