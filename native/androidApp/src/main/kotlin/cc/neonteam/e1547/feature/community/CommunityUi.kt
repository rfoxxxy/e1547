package cc.neonteam.e1547.feature.community

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.Dp
import cc.neonteam.e1547.core.api.NativeSession
import cc.neonteam.e1547.core.media.imageRequest
import coil3.compose.AsyncImage
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.R

/** An author's avatar beside their name; the name's initial stands in while loading or without an avatar. */
@Composable
fun UserAvatar(state: AvatarState, name: String, session: NativeSession, size: Dp = 24.dp) {
    val url = (state as? AvatarState.Image)?.url
    var loaded by remember(url, session.generation) { mutableStateOf(false) }
    Box(Modifier.size(size).clip(CircleShape).background(MaterialTheme.colorScheme.secondaryContainer).clearAndSetSemantics {},
        contentAlignment = Alignment.Center) {
        if (!loaded) Text(name.firstOrNull(Char::isLetterOrDigit)?.uppercase() ?: "?", style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSecondaryContainer)
        if (url != null) {
            val pixels = with(LocalDensity.current) { size.roundToPx() }
            val context = LocalContext.current
            val request = remember(context, session.generation, url, pixels) { imageRequest(context, session, url, pixels, fill = true) }
            AsyncImage(request, null, Modifier.matchParentSize().alpha(if (loaded) 1f else 0f), contentScale = ContentScale.Crop,
                onSuccess = { loaded = true }, onError = { loaded = false })
        }
    }
}

@Composable
fun ChoiceField(@StringRes label: Int, selected: String, choices: List<Pair<String, Int>>, onSelect: (String) -> Unit, modifier: Modifier = Modifier) {
    var expanded by remember { mutableStateOf(false) }
    Box(modifier) {
        OutlinedButton(onClick = { expanded = true }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
            Text(stringResource(label) + ": " + stringResource(choices.firstOrNull { it.first == selected }?.second ?: R.string.community_any))
        }
        DropdownMenu(expanded, { expanded = false }) {
            choices.forEach { (value, title) -> DropdownMenuItem(text = { Text(stringResource(title)) }, onClick = { expanded = false; onSelect(value) }) }
        }
    }
}

@Composable
fun FlowActions(@StringRes primary: Int, enabled: Boolean, busy: Boolean, onCancel: () -> Unit, onSubmit: () -> Unit) {
    Surface {
        Row(Modifier.fillMaxWidth().imePadding().padding(horizontal = 20.dp, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            OutlinedButton(onClick = onCancel, enabled = !busy, modifier = Modifier.weight(1f).heightIn(min = 56.dp)) {
                Text(stringResource(R.string.action_cancel), style = MaterialTheme.typography.titleMedium)
            }
            Button(onClick = onSubmit, enabled = enabled && !busy, modifier = Modifier.weight(1f).heightIn(min = 56.dp)) {
                if (busy) CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
                else Text(stringResource(primary), style = MaterialTheme.typography.titleMedium)
            }
        }
    }
}

@Composable
fun CopyAndShare(id: Long, url: String, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        TextButton(onClick = { copyText(context, id.toString()) }) { Text(stringResource(R.string.community_copy_id)) }
        TextButton(onClick = { shareText(context, url) }) { Text(stringResource(R.string.community_share)) }
    }
}
fun copyText(context: Context, text: String) { context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("", text)) }
fun shareText(context: Context, text: String) { context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), null)) }

val topicCategories = listOf("" to R.string.community_any, "1" to R.string.forum_general,
    "11" to R.string.forum_site, "10" to R.string.forum_tags, "2" to R.string.forum_aliases,
    "3" to R.string.forum_art, "5" to R.string.forum_off_topic, "9" to R.string.forum_tools)
