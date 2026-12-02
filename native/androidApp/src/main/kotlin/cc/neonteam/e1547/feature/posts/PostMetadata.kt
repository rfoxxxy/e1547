package cc.neonteam.e1547.feature.posts

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.text.format.Formatter
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.api.NativeSession
import cc.neonteam.e1547.core.links.openExternalBrowser
import cc.neonteam.e1547.core.media.remoteMediaUrl
import cc.neonteam.e1547.feature.markup.DTextView
import cc.neonteam.e1547.ui.navigation.AppIcon
import e1547.api.ApiPost
import java.time.OffsetDateTime
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.ZoneId

@Composable
fun PostMetadata(post: ApiPost, session: NativeSession, onFullscreen: () -> Unit, onSearch: (String) -> Unit, onOpenLink: (String) -> Unit, onEdit: () -> Unit, onReport: (Boolean) -> Unit) {
    val context = LocalContext.current
    val pageUrl = "${session.identity.host}/posts/${post.id}"
    val title = stringResource(R.string.posts_post_title, post.id)
    var more by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        TextButton(onClick = onFullscreen) { Text(stringResource(R.string.posts_fullscreen)) }
        TextButton(onClick = { openExternalBrowser(context, post.fileUrl ?: pageUrl) }, enabled = remoteMediaUrl(post.fileUrl) != null) { Text(stringResource(R.string.posts_original)) }
        Box {
            IconButton(onClick = { more = true }) { AppIcon(R.drawable.ic_more, stringResource(R.string.posts_options)) }
            DropdownMenu(more, { more = false }) {
                DropdownMenuItem(text = { Text(stringResource(R.string.post_edit)) }, onClick = { more = false; onEdit() })
                DropdownMenuItem(text = { Text(stringResource(R.string.community_report)) }, onClick = { more = false; onReport(false) })
                DropdownMenuItem(text = { Text(stringResource(R.string.flag_title)) }, onClick = { more = false; onReport(true) })
                DropdownMenuItem(text = { Text(stringResource(R.string.action_open_browser)) }, onClick = { more = false; openExternalBrowser(context, pageUrl) })
                DropdownMenuItem(text = { Text(stringResource(R.string.posts_copy_link)) }, onClick = {
                    more = false
                    context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText(title, pageUrl))
                })
                DropdownMenuItem(text = { Text(stringResource(R.string.posts_share_link)) }, onClick = {
                    more = false
                    context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, pageUrl), null))
                })
            }
        }
    }
    Text(stringResource(R.string.posts_post_title, post.id), style = MaterialTheme.typography.titleMedium)
    Text(stringResource(R.string.posts_count_score, post.score, post.favoriteCount), style = MaterialTheme.typography.bodyMedium)
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        TextButton(onClick = { onSearch("rating:${post.rating}") }) { Text(stringResource(when (post.rating) { "q" -> R.string.posts_questionable; "e" -> R.string.posts_explicit; else -> R.string.posts_safe })) }
        TextButton(onClick = { onSearch("type:${post.fileExtension}") }) { Text(post.fileExtension.uppercase()) }
    }
    Text(stringResource(R.string.posts_file_details, post.width, post.height, Formatter.formatShortFileSize(context, post.fileSize)), style = MaterialTheme.typography.bodyMedium)
    if (post.createdAt.isNotBlank()) Text(stringResource(R.string.posts_created, formatPostDate(post.createdAt)), style = MaterialTheme.typography.bodyMedium)
    post.updatedAt?.let { Text(stringResource(R.string.posts_updated, formatPostDate(it)), style = MaterialTheme.typography.bodyMedium) }
    TextButton(onClick = { onOpenLink("/users/${post.uploaderId}") }) { Text(stringResource(R.string.posts_uploader, post.uploaderName ?: "#${post.uploaderId}")) }
    TextButton(onClick = { onOpenLink("${session.identity.host}/comments?search[post_id]=${post.id}") }) { Text(stringResource(R.string.posts_comments, post.commentCount)) }
    post.deletionReason?.takeIf(String::isNotBlank)?.let {
        HorizontalDivider(Modifier.padding(vertical = 8.dp))
        Text(stringResource(R.string.posts_deletion), style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.error)
        DTextView(it, onOpenLink)
    }
}

private fun formatPostDate(value: String): String = runCatching {
    OffsetDateTime.parse(value).atZoneSameInstant(ZoneId.systemDefault()).format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM))
}.getOrDefault(value)
