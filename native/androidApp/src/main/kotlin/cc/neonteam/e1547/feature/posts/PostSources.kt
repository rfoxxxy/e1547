package cc.neonteam.e1547.feature.posts

import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.media.remoteMediaUrl
import cc.neonteam.e1547.feature.community.copyText
import coil3.compose.AsyncImage

@Composable
internal fun PostSources(sources: List<String>, onOpenLink: (String) -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    Column(modifier) {
        Text(stringResource(R.string.posts_sources), style = MaterialTheme.typography.titleMedium)
        // A source URL is not a unique row key. Preserve repeated strings and their order.
        sources.forEachIndexed { index, source -> key(index, source) {
            var menu by remember { mutableStateOf(false) }
            val canOpen = remoteMediaUrl(source) != null
            Box {
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).combinedClickable(
                    onClick = { if (canOpen) onOpenLink(source) },
                    onLongClick = { menu = true }, onLongClickLabel = stringResource(R.string.posts_source_options), role = Role.Button,
                ).padding(horizontal = 12.dp, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (canOpen) SiteFavicon(source)
                    Text(source, color = if (canOpen) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                        style = MaterialTheme.typography.labelLarge)
                }
                DropdownMenu(menu, { menu = false }) {
                    DropdownMenuItem(text = { Text(stringResource(R.string.action_copy_link)) }, onClick = { menu = false; copyText(context, source) })
                    DropdownMenuItem(text = { Text(stringResource(R.string.action_open_link)) }, enabled = canOpen,
                        onClick = { menu = false; onOpenLink(source) })
                }
            }
        } }
    }
}

/** The site's bundled favicon, or a globe for sites the reference's table does not know. */
@Composable
internal fun SiteFavicon(url: String, modifier: Modifier = Modifier) {
    val host = remember(url) { Favicons.host(url) }
    if (host == null) Icon(painterResource(R.drawable.ic_public), null, modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
    else AsyncImage("file:///android_asset/${Favicons.asset(host)}", null, modifier.size(16.dp).clip(RoundedCornerShape(4.dp)))
}
