package cc.neonteam.e1547.feature.tasks

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.media.imageRequest
import cc.neonteam.e1547.feature.blacklist.BlacklistMatcher
import cc.neonteam.e1547.feature.posts.blacklistProjection
import cc.neonteam.e1547.ui.navigation.AppIcon
import coil3.compose.AsyncImage

@Composable
internal fun TaskThumbnail(task: TaskRecord, session: NativeSession?, rules: List<String>?) {
    val url by produceState<String?>(null, task.id, session?.generation, rules) {
        value = null
        if (session?.identity?.id == task.identityId && rules != null && task.previewUrl != null) {
            val post = session.client.awaitPost(task.postId).post
            if (post != null && !post.deleted && !BlacklistMatcher.denies(post.blacklistProjection(), rules)) {
                value = task.previewUrl.takeIf { it == post.previewUrl || it == post.sampleUrl }
            }
        }
    }
    Surface(Modifier.size(56.dp), shape = RoundedCornerShape(8.dp), color = MaterialTheme.colorScheme.surfaceContainerHigh) {
        if (url != null && session != null) AsyncImage(imageRequest(LocalContext.current, session, url, 160), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        else Box(contentAlignment = Alignment.Center) { AppIcon(if (task.action == TaskAction.DOWNLOAD) R.drawable.ic_download else R.drawable.ic_favorite) }
    }
}
