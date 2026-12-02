package cc.neonteam.e1547.feature.posts

import android.content.Intent
import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.Velocity
import cc.neonteam.e1547.core.media.ImageProgress
import cc.neonteam.e1547.core.media.mediaCacheKey
import cc.neonteam.e1547.ui.navigation.DragDismiss
import cc.neonteam.e1547.ui.navigation.SwipeToClose
import cc.neonteam.e1547.ui.navigation.postHero
import cc.neonteam.e1547.ui.navigation.rememberDragDismiss
import kotlinx.coroutines.delay
import me.saket.telephoto.zoomable.rememberZoomableImageState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import cc.neonteam.e1547.feature.tasks.resource
import cc.neonteam.e1547.R
import cc.neonteam.e1547.toAppError
import cc.neonteam.e1547.core.api.NativeSession
import cc.neonteam.e1547.core.media.PostVideo
import cc.neonteam.e1547.core.media.imageRequest
import cc.neonteam.e1547.core.media.remoteMediaUrl
import cc.neonteam.e1547.feature.community.DiscoveryKind
import cc.neonteam.e1547.feature.community.DiscoveryScreen
import cc.neonteam.e1547.feature.markup.DTextView
import cc.neonteam.e1547.feature.tags.ArtistTags
import cc.neonteam.e1547.feature.tags.tagMark
import cc.neonteam.e1547.core.storage.SavedExpressionRecord
import cc.neonteam.e1547.ui.navigation.ErrorNotice
import cc.neonteam.e1547.ui.navigation.errorText
import coil3.SingletonImageLoader
import coil3.compose.AsyncImage
import e1547.api.ApiPost
import me.saket.telephoto.zoomable.coil3.ZoomableAsyncImage

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PostDetailScreen(identityId: String, postId: Long, fullscreen: Boolean, onFullscreen: (Boolean) -> Unit,
    onOpenPost: (Long) -> Unit, onSearch: (String) -> Unit, onOpenLink: (String) -> Unit, onChallenge: () -> Unit,
    onClose: () -> Unit,
    onSignIn: () -> Unit,
    onEdit: (Long) -> Unit,
    onTagInfo: (String) -> Unit = {},
    onReport: (Long, Boolean) -> Unit = { _, _ -> },
    gallery: String? = null,
    onOpenGallery: (String, Long) -> Unit = { _, id -> onOpenPost(id) },
    modifier: Modifier = Modifier) {
    val activity = LocalActivity.current as ComponentActivity
    val model: PostDetailViewModel = viewModel(key = "$identityId:post:$postId" + gallery?.let { ":$it" }.orEmpty(), factory = activity.defaultViewModelProviderFactory)
    LaunchedEffect(model, postId) { model.initialize(postId, gallery) }
    val state by model.state.collectAsStateWithLifecycle()
    val session by model.sessions.session.collectAsStateWithLifecycle()
    val settings by model.settings.collectAsStateWithLifecycle()
    val rules by model.rules.collectAsStateWithLifecycle()
    val follows by model.follows.collectAsStateWithLifecycle()
    val recommendations by model.recommendations.collectAsStateWithLifecycle()
    val mutation by model.mutations.state.collectAsStateWithLifecycle()
    val sharing by model.sharing.collectAsStateWithLifecycle()
    val sharedFile by model.sharedFile.collectAsStateWithLifecycle()
    val shareError by model.shareError.collectAsStateWithLifecycle()
    val shareContext = LocalContext.current
    val presentation = cc.neonteam.e1547.ui.navigation.LocalPresentationGate.current
    LaunchedEffect(sharedFile, presentation.allowed) { if (presentation.isAllowed()) sharedFile?.let { (uri, extension) -> cc.neonteam.e1547.core.files.shareFile(shareContext, uri, extension); model.consumeShare() } }
    val pager = rememberPagerState { state.posts.size }
    val dismiss = rememberDragDismiss(settings.swipeToClose)
    var chrome by rememberSaveable { mutableStateOf(true) }
    var infoTag by remember(model) { mutableStateOf<String?>(null) }
    LaunchedEffect(state.closed) { if (state.closed) { onFullscreen(false); onClose() } }
    LaunchedEffect(state.selectedId, state.posts.size, state.gallery) {
        val gallery = state.gallery
        if (gallery != null && !gallery.loading && !gallery.exhausted && gallery.error == null &&
            state.posts.indexOfFirst { it.id == state.selectedId } >= state.posts.size - 3) model.extend()
    }
    BackHandler(fullscreen) { onFullscreen(false) }
    DisposableEffect(fullscreen, activity) {
        val controller = WindowCompat.getInsetsController(activity.window, activity.window.decorView)
        if (fullscreen) {
            controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller.hide(WindowInsetsCompat.Type.systemBars())
        }
        onDispose { if (fullscreen) controller.show(WindowInsetsCompat.Type.systemBars()) }
    }
    LaunchedEffect(state.selectedId, state.posts.map { it.id }) {
        val index = state.posts.indexOfFirst { it.id == state.selectedId }
        if (index >= 0 && pager.currentPage != index) pager.scrollToPage(index)
    }
    LaunchedEffect(pager, state.posts.map { it.id }) {
        snapshotFlow { pager.settledPage }.collect { page -> state.posts.getOrNull(page)?.let { model.select(it.id) } }
    }
    val active = session
    val displayedPost = state.posts.getOrNull(pager.settledPage)?.takeIf { !pager.isScrollInProgress && it.id == state.selectedId }
    LaunchedEffect(model, active?.generation, displayedPost, presentation.allowed) {
        if (active != null && displayedPost != null && presentation.isAllowed()) model.recordVisit(active, displayedPost)
    }
    val context = LocalContext.current
    val preloadWidth = LocalWindowInfo.current.containerSize.width
    DisposableEffect(state.selectedId, active?.generation, state.posts, rules, state.allowedPosts, state.closed) {
        val index = state.posts.indexOfFirst { it.id == state.selectedId }
        val requests = if (active == null || state.closed) emptyList() else listOf(index - 1, index + 1).mapNotNull { state.posts.getOrNull(it) }.filter { model.canDisplay(it, rules) }.mapNotNull { post ->
            val url = post.sampleUrl ?: post.previewUrl
            if (url == null) null else SingletonImageLoader.get(context).enqueue(imageRequest(context, active, url, preloadWidth))
        }
        onDispose { requests.forEach { it.dispose() } }
    }
    Column(modifier.fillMaxSize()) {
        state.error?.let { ErrorNotice(it, model::retry, onChallenge) }
        mutation.errors[state.selectedId]?.let { failure ->
            Snackbar(action = { TextButton(onClick = { if (failure == cc.neonteam.e1547.AppError.CHALLENGE) onChallenge() else model.mutations.clearError(state.selectedId) }) {
                Text(stringResource(if (failure == cc.neonteam.e1547.AppError.CHALLENGE) R.string.action_verify else R.string.action_dismiss))
            } }) { Text(errorText(failure)) }
        }
        state.gallery?.error?.let { ErrorNotice(it.toAppError(), model::extend, onChallenge) }
        if (state.loading || state.gallery?.loading == true) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (state.posts.isEmpty()) Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            if (state.loading) CircularProgressIndicator() else Text(stringResource(R.string.posts_unavailable))
        } else if (active != null) HorizontalPager(pager, key = { state.posts[it].id }, modifier = Modifier.weight(1f), userScrollEnabled = dismiss?.dragging != true) { index ->
            val post = state.posts[index]
            val visible = model.canDisplay(post, rules)
            DetailPage(post, active, current = index == pager.currentPage, fullscreen, chrome, settings.muted, model::mute, settings.videoQualityPixels,
                model.position(post.id), { model.savePosition(post.id, it) }, !visible, rules == null && !visible, { model.allow(post.id) }, { onFullscreen(!fullscreen); chrome = true }, { chrome = !chrome },
                onOpenPost, onSearch, onOpenLink,
                rules = rules,
                follows = follows,
                recommendations = recommendations[post.id],
                onLoadRecommendations = { model.loadRecommendations(post.id) },
                onOpenGallery = onOpenGallery,
                actionContent = { PostActions(post, post.id in mutation.busy, active.identity.isGuest, onSignIn,
                    { model.mutations.favorite(post, settings.upvoteFavorites) }, { model.mutations.vote(post, it) })
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        OutlinedButton({ model.download(post) }, enabled = !post.deleted && remoteMediaUrl(post.fileUrl) != null, modifier = Modifier.weight(1f).heightIn(min = 48.dp)) { Text(stringResource(R.string.tasks_download)) }
                        OutlinedButton({ model.share(post) }, enabled = !sharing && !post.deleted && remoteMediaUrl(post.fileUrl) != null, modifier = Modifier.weight(1f).heightIn(min = 48.dp)) { Text(stringResource(if (sharing) R.string.tasks_preparing_share else R.string.tasks_share_file)) }
                    }
                    shareError?.let { Text(stringResource(it.resource()), color = MaterialTheme.colorScheme.error) }
                },
                onEdit = { if (active.identity.isGuest) onSignIn() else onEdit(post.id) },
                onTagInfo = { tag -> if (state.originatingQuery != null) infoTag = tag else onTagInfo(tag) },
                onReport = { if (active.identity.isGuest) onSignIn() else onReport(post.id, it) },
                dismiss = dismiss, swipeToClose = settings.swipeToClose)
        }
    }
    val originatingQuery = state.originatingQuery
    if (originatingQuery != null) infoTag?.let { tag -> ModalBottomSheet(onDismissRequest = { infoTag = null }) {
        Box(Modifier.fillMaxHeight(0.9f)) {
            DiscoveryScreen(identityId, DiscoveryKind.TAG, tag,
                onOpenLink = { infoTag = null; onOpenLink(it) }, onSearch = { infoTag = null; onSearch(it) },
                onReport = {}, onSignIn = onSignIn, onChallenge = onChallenge,
                originatingQuery = originatingQuery, onChangeQuery = { model.changeQuery(it); infoTag = null })
        }
    } }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun DetailPage(post: ApiPost, session: NativeSession, current: Boolean, fullscreen: Boolean, chrome: Boolean,
    muted: Boolean, onMuted: (Boolean) -> Unit, qualityPixels: Long, initialPosition: Long, onPosition: (Long) -> Unit, hidden: Boolean, rulesLoading: Boolean, onAllow: () -> Unit, onFullscreen: () -> Unit, onChrome: () -> Unit,
    onOpenPost: (Long) -> Unit, onSearch: (String) -> Unit, onOpenLink: (String) -> Unit,
    rules: List<String>?, follows: List<SavedExpressionRecord> = emptyList(), recommendations: RecommendationState? = null, onLoadRecommendations: () -> Unit = {},
    onOpenGallery: (String, Long) -> Unit = { _, _ -> },
    actionContent: @Composable () -> Unit, onEdit: () -> Unit, onTagInfo: (String) -> Unit, onReport: (Boolean) -> Unit,
    dismiss: DragDismiss? = null, swipeToClose: Boolean = false) {
    val context = LocalContext.current
    val density = LocalDensity.current
    val ratio = if (post.width > 0 && post.height > 0) post.width.toFloat() / post.height else 1f
    val scroll = rememberScrollState()
    val fullscreenScroll = rememberScrollState()
    val zoom = rememberZoomableImageState()
    val zoomed = { (zoom.zoomableState.zoomFraction ?: 0f) > 0.01f }
    val gestureArea by rememberUpdatedState(rememberSystemGestureArea())
    var pageCoordinates by remember { mutableStateOf<LayoutCoordinates?>(null) }
    // Decided when a finger lands: only a gesture that starts at the top of an unzoomed page drags it closed.
    var dragFromTop by remember { mutableStateOf(false) }
    val closing = remember(dismiss, scroll) { DismissScroll(dismiss) { dragFromTop } }
    val image = !hidden && !rulesLoading && !post.deleted && remoteMediaUrl(post.fileUrl) != null &&
        post.fileExtension.lowercase() !in setOf("mp4", "webm", "swf")
    BoxWithConstraints(Modifier.fillMaxSize().onPlaced { pageCoordinates = it }.then(if (dismiss == null || fullscreen) Modifier else Modifier
        .pointerInput(dismiss) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                dragFromTop = SwipeToClose.eligible(enabled = true, atTop = scroll.value == 0, zoomed = zoomed(),
                    inSystemGestureArea = gestureArea(pageCoordinates, down.position))
            }
        }.nestedScroll(closing))) {
        val mediaHeight = if (fullscreen) maxHeight else minOf(maxWidth / ratio, maxHeight * 0.65f)
        val mediaWidth = maxWidth
        // Preserve both composition and the normal scroll range while fullscreen
        // uses its own zero-offset viewport. Collapsing the normal scroll content
        // would otherwise clamp its saved position before returning.
        val pageModifier = Modifier.fillMaxSize().verticalScroll(if (fullscreen) fullscreenScroll else scroll, enabled = !fullscreen)
        // Fullscreen is closed by dragging the media itself, up or down, as the reference's fullscreen page.
        var fullscreenDrag by remember { mutableFloatStateOf(0f) }
        var fullscreenDragAllowed by remember { mutableStateOf(false) }
        val fullscreenDragState = rememberDraggableState { delta -> if (fullscreenDragAllowed) fullscreenDrag += delta }
        val mediaDrag = if (!fullscreen || !swipeToClose) Modifier else Modifier.draggable(fullscreenDragState, Orientation.Vertical,
            enabled = !zoomed(), onDragStarted = { position -> fullscreenDragAllowed = !gestureArea(pageCoordinates, position) },
            onDragStopped = { velocity ->
                val closes = fullscreenDragAllowed && with(density) { SwipeToClose.closes(fullscreenDrag.toDp().value, velocity.toDp().value) }
                fullscreenDragAllowed = false
                if (closes) { fullscreenDrag = 0f; onFullscreen() }
                else animate(fullscreenDrag, 0f, animationSpec = tween(300)) { value, _ -> fullscreenDrag = value }
            }).graphicsLayer {
                translationY = fullscreenDrag
                val scale = SwipeToClose.scale(fullscreenDrag.toDp().value)
                scaleX = scale; scaleY = scale
            }
        Column(pageModifier.testTag("post_detail_page")) {
            Box(mediaDrag.then(postHero(post.id, enabled = current && image && !fullscreen && dismiss?.engaged != true)).fillMaxWidth().height(mediaHeight).testTag("post_detail_media"), contentAlignment = Alignment.Center) {
                when {
                    rulesLoading -> CircularProgressIndicator()
                    hidden -> Column(Modifier.padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(stringResource(R.string.posts_hidden))
                        Button(onClick = onAllow, modifier = Modifier.padding(top = 16.dp).heightIn(min = 56.dp)) { Text(stringResource(R.string.posts_show_once)) }
                    }
                    post.deleted || remoteMediaUrl(post.fileUrl) == null -> Text(stringResource(if (post.deleted) R.string.posts_deleted else R.string.posts_unavailable))
                    post.fileExtension.lowercase() in setOf("mp4", "webm") && current -> PostVideo(post, session, muted, onMuted, qualityPixels, initialPosition, onPosition, Modifier.fillMaxSize())
                    post.fileExtension.lowercase() == "swf" -> Column(Modifier.padding(20.dp)) {
                        Text(stringResource(R.string.media_unsupported))
                        TextButton(onClick = { onOpenLink(post.fileUrl.orEmpty()) }) { Text(stringResource(R.string.posts_original)) }
                    }
                    !current -> AsyncImage(imageRequest(context, session, post.previewUrl), null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
                    else -> {
                        val url = post.fileUrl ?: post.sampleUrl
                        var retry by remember(url) { mutableIntStateOf(0) }
                        var imageState by remember(url, retry) { mutableIntStateOf(0) }
                        // The grid's cached sample stands in while the full file downloads.
                        val request = remember(session.generation, url, retry) { imageRequest(context, session, url).newBuilder()
                            .placeholderMemoryCacheKey(mediaCacheKey(session, postSampleImage(post) ?: post.previewUrl))
                            .listener(onSuccess = { _, _ -> imageState = 1 }, onError = { _, _ -> imageState = 2 }).build() }
                        key(retry) {
                            ZoomableAsyncImage(request, stringResource(R.string.posts_open, post.id), modifier = Modifier.fillMaxSize(),
                                state = zoom, onClick = { if (fullscreen) onChrome() else onFullscreen() })
                        }
                        if (imageState == 0) ImageLoadBar(url, retry, post, mediaWidth, mediaHeight, Modifier.align(Alignment.TopCenter))
                        if (imageState == 2) Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            Text(stringResource(R.string.media_failed))
                            Button(onClick = { retry++ }, modifier = Modifier.padding(12.dp).heightIn(min = 56.dp)) { Text(stringResource(R.string.action_retry)) }
                        }
                    }
                }
                if (fullscreen && chrome) TextButton(onClick = onFullscreen, modifier = Modifier.align(Alignment.TopStart).statusBarsPadding()
                    .graphicsLayer { alpha = SwipeToClose.chromeAlpha(fullscreenDrag.toDp().value) }) {
                    Text(stringResource(R.string.posts_exit_fullscreen))
                }
            }
            val metadataModifier = if (fullscreen) Modifier.height(0.dp).clipToBounds().clearAndSetSemantics {}
                else Modifier.graphicsLayer { alpha = dismiss?.let { SwipeToClose.chromeAlpha(it.offset.toDp().value) } ?: 1f }
            Column(metadataModifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Column {
                    actionContent()
                    PostMetadata(post, session, onFullscreen, onSearch, onOpenLink, onEdit, onReport)
                }
                if (post.description.isNotEmpty()) Column {
                    Text(stringResource(R.string.posts_description), style = MaterialTheme.typography.titleMedium)
                    FoldedDescription { PostDText(post.description, session, rules, onOpenLink) }
                }
                val artists = remember(post.tags) { ArtistTags.filter(post.tags["artist"].orEmpty()) }
                if (artists.isNotEmpty()) {
                    LaunchedEffect(post.id, session.generation) { onLoadRecommendations() }
                    ArtistRecommendations(recommendations, rules, session, onAll = { onSearch(ArtistTags.search(artists)) },
                        onOpen = { ids, id -> onOpenGallery(RelatedGallery.ids(ids), id) })
                }
                post.tags.filterValues { it.isNotEmpty() }.forEach { (category, tags) -> key(category) { Column {
                    Text(category.replace('_', ' '), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        tags.forEach { tag -> PostTagChip(tag, category, tagMark(tag, rules, follows), { onSearch(tag) }, { onTagInfo(tag) }) }
                    }
                } } }
                if (post.sources.isNotEmpty()) PostSources(post.sources, onOpenLink)
                if (post.parentId != null || post.children.isNotEmpty() || post.poolIds.isNotEmpty()) Column {
                    Text(stringResource(R.string.posts_relations), style = MaterialTheme.typography.titleMedium)
                    post.parentId?.let { id -> TextButton(onClick = { onOpenPost(id) }) { Text(stringResource(R.string.posts_parent, id)) } }
                    post.children.forEach { id -> TextButton(onClick = { onOpenGallery(RelatedGallery.children(post.id), id) }) { Text(stringResource(R.string.posts_child, id)) } }
                    post.poolIds.forEach { id -> TextButton(onClick = { onOpenLink("${session.identity.host}/pools/$id") }) { Text(stringResource(R.string.posts_pool, id)) } }
                }
            }
        }
    }
}

/**
 * The reference's image loading bar: after a short patience, a thin bar on the top edge of the
 * fitted image fills with the download, or runs indeterminate while its size is unknown.
 */
@Composable
private fun ImageLoadBar(url: String?, retry: Int, post: ApiPost, width: Dp, height: Dp, modifier: Modifier = Modifier) {
    var fraction by remember(url, retry) { mutableStateOf<Float?>(null) }
    var patient by remember(url, retry) { mutableStateOf(false) }
    DisposableEffect(url, retry) {
        val stop = url?.let { ImageProgress.listen(it) { value -> fraction = value } }
        onDispose { stop?.invoke() }
    }
    LaunchedEffect(url, retry) { delay(250); patient = true }
    if (!patient) return
    val density = LocalDensity.current
    val top = with(density) { ImageProgress.fittedTop(width.toPx(), height.toPx(), post.width, post.height).toDp() }
    val barModifier = modifier.padding(top = top).fillMaxWidth().height(3.dp).testTag("post_image_progress")
    val value = fraction
    if (value == null) LinearProgressIndicator(barModifier)
    else LinearProgressIndicator(progress = { value }, modifier = barModifier, gapSize = 0.dp, drawStopIndicator = {})
}

/** Hands the leftover downward scroll of a page that started at its top to the drag-to-close. */
private class DismissScroll(private val dismiss: DragDismiss?, private val fromTop: () -> Boolean) : NestedScrollConnection {
    override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
        val drag = dismiss ?: return Offset.Zero
        // Dragging back up first returns the page before the content scrolls.
        if (source != NestedScrollSource.UserInput || !drag.dragging || available.y >= 0f) return Offset.Zero
        return Offset(0f, drag.drag(available.y))
    }
    override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
        val drag = dismiss ?: return Offset.Zero
        if (source != NestedScrollSource.UserInput || available.y <= 0f || !fromTop()) return Offset.Zero
        return Offset(0f, drag.drag(available.y))
    }
    override suspend fun onPreFling(available: Velocity): Velocity {
        val drag = dismiss ?: return Velocity.Zero
        if (!drag.dragging) return Velocity.Zero
        drag.release(available.y)
        return available
    }
}

/** Whether a window position lies in the system's own edge-gesture areas (back, home). */
@Composable
private fun rememberSystemGestureArea(): (LayoutCoordinates?, Offset) -> Boolean {
    val insets = WindowInsets.systemGestures
    val density = LocalDensity.current
    val direction = LocalLayoutDirection.current
    val window = LocalWindowInfo.current.containerSize
    val left = insets.getLeft(density, direction); val right = insets.getRight(density, direction)
    val top = insets.getTop(density); val bottom = insets.getBottom(density)
    return remember(left, right, top, bottom, window) { { coordinates, position ->
        val point = coordinates?.takeIf { it.isAttached }?.localToWindow(position)
        point != null && (point.x < left || point.x > window.width - right || point.y < top || point.y > window.height - bottom)
    } }
}
