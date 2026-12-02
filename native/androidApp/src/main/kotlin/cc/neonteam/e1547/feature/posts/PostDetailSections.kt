package cc.neonteam.e1547.feature.posts

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.api.NativeSession
import cc.neonteam.e1547.core.media.imageRequest
import cc.neonteam.e1547.feature.tags.TagCategory
import cc.neonteam.e1547.feature.tags.TagMark
import cc.neonteam.e1547.feature.tags.tagCategoryColor
import cc.neonteam.e1547.ui.navigation.AppIcon
import coil3.compose.AsyncImage
import kotlin.math.max
import kotlin.math.min

/** Reference `ColoredCard`: a category stripe, widened to hold the tag's status mark. */
@Composable
internal fun PostTagChip(tag: String, category: String, mark: TagMark?, onSearch: () -> Unit, onInfo: () -> Unit) {
    val stripe = tagCategoryColor(TagCategory.byName(category))
    Surface(shape = MaterialTheme.shapes.small, color = MaterialTheme.colorScheme.surfaceContainerHigh,
        modifier = Modifier.padding(vertical = 4.dp).combinedClickable(onClick = onSearch, onLongClick = onInfo, onLongClickLabel = stringResource(R.string.tags_info))) {
        Row(Modifier.height(IntrinsicSize.Min)) {
            Box(Modifier.fillMaxHeight().width(if (mark == null) 5.dp else 26.dp).background(stripe).testTag("tag_stripe"), contentAlignment = Alignment.Center) {
                mark?.let { Icon(painterResource(it.icon), stringResource(it.label), Modifier.size(16.dp), tint = Color.Black.copy(alpha = 0.78f)) }
            }
            Text(tag.replace('_', ' '), Modifier.padding(start = 8.dp, end = 12.dp, top = 8.dp, bottom = 8.dp), style = MaterialTheme.typography.labelLarge)
        }
    }
}

private val TagMark.icon get() = when (this) {
    TagMark.BLOCKED -> R.drawable.ic_block
    TagMark.NOTIFY -> R.drawable.ic_notifications_active
    TagMark.UPDATE -> R.drawable.ic_person_add
    TagMark.BOOKMARK -> R.drawable.ic_bookmark
}
private val TagMark.label get() = when (this) {
    TagMark.BLOCKED -> R.string.tags_mark_blacklisted
    TagMark.NOTIFY -> R.string.tags_mark_notify
    TagMark.UPDATE -> R.string.tags_mark_update
    TagMark.BOOKMARK -> R.string.tags_mark_bookmark
}

/** Reference `DTextFold`: long descriptions stop at [DescriptionFold.LINES] lines behind a fade until expanded. */
@Composable
internal fun FoldedDescription(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    var overflows by remember { mutableStateOf(false) }
    val lineHeight = MaterialTheme.typography.bodyMedium.lineHeight.takeIf { it.isSp } ?: 20.sp
    val line = with(LocalDensity.current) { lineHeight.roundToPx() }
    val fade = MaterialTheme.colorScheme.background
    Column(modifier) {
        Layout(content, Modifier.testTag("post_description_fold").clipToBounds().drawWithContent {
            drawContent()
            if (overflows && !expanded) drawRect(Brush.verticalGradient(listOf(fade.copy(alpha = 0f), fade), startY = size.height - line, endY = size.height),
                topLeft = Offset(0f, size.height - line), size = Size(size.width, line.toFloat()))
        }) { measurables, constraints ->
            val placeable = measurables.single().measure(constraints.copy(minHeight = 0, maxHeight = Constraints.Infinity))
            // Measured in both states: a page restored expanded must still offer to fold.
            DescriptionFold.overflows(placeable.height, line).let { if (it != overflows) overflows = it }
            layout(placeable.width, DescriptionFold.height(placeable.height, line, expanded)) { placeable.place(0, 0) }
        }
        if (overflows) TextButton(onClick = { expanded = !expanded }) { Text(stringResource(if (expanded) R.string.posts_show_less else R.string.posts_show_more)) }
    }
}

/** Reference `ArtistRecommendations`: one row of square tiles that fit the width, hidden on failure or when nothing is shown. */
@Composable
internal fun ArtistRecommendations(state: RecommendationState?, rules: List<String>?, session: NativeSession, onAll: () -> Unit, onOpen: (List<Long>, Long) -> Unit) {
    if (state == RecommendationState.Failed) return
    val shown = (state as? RecommendationState.Loaded)?.posts?.let { posts -> rules?.let { Recommendations.visible(posts, it) } }
    if (shown?.isEmpty() == true) return
    Column(Modifier.testTag("artist_recommendations")) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.posts_from_artist), style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
            TextButton(onClick = onAll) {
                Text(stringResource(R.string.posts_see_all))
                AppIcon(R.drawable.ic_arrow_forward, modifier = Modifier.padding(start = 4.dp).size(18.dp))
            }
        }
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            val slots = max(1, (maxWidth / 100.dp).toInt())
            val context = LocalContext.current
            val tile = with(LocalDensity.current) { (maxWidth / slots).roundToPx() }
            Row(Modifier.fillMaxWidth()) {
                val count = if (shown == null) min(slots, 6) else min(slots, shown.size)
                repeat(count) { index ->
                    val post = shown?.get(index)
                    val box = Modifier.weight(1f).aspectRatio(1f).padding(4.dp).clip(MaterialTheme.shapes.small).background(MaterialTheme.colorScheme.surfaceContainerHigh)
                    if (post == null) Box(box)
                    else AsyncImage(remember(session.generation, post.id, tile) { imageRequest(context, session, post.previewUrl, tile, fill = true) },
                        stringResource(R.string.posts_open, post.id), contentScale = ContentScale.Crop,
                        modifier = box.clickable { onOpen(shown.map { it.id }, post.id) })
                }
                repeat(slots - count) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}
