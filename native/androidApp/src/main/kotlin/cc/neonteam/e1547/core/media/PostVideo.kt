package cc.neonteam.e1547.core.media

import android.view.GestureDetector
import android.view.MotionEvent
import android.os.SystemClock
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.ui.Alignment
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import cc.neonteam.e1547.core.resources.appPluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.MediaItem
import androidx.media3.common.AudioAttributes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.datasource.ResolvingDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.PlayerView
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.api.NativeSession
import e1547.api.ApiPost
import e1547.api.MediaVariant
import kotlinx.coroutines.delay

/** Only the currently visible post composes this owner. Fullscreen changes its bounds, not its player. */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
@Composable
fun PostVideo(post: ApiPost, session: NativeSession, muted: Boolean, onMuted: (Boolean) -> Unit,
    qualityPixels: Long = 0, initialPosition: Long = 0, onPosition: (Long) -> Unit = {}, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val presentation = cc.neonteam.e1547.ui.navigation.LocalPresentationGate.current
    val mayPresent by rememberUpdatedState(presentation.isAllowed)
    val variants = remember(post) {
        val playable = post.mediaVariants.filter { remoteMediaUrl(it.url) != null }.filter { it.container?.lowercase() in setOf("mp4", "webm") || it.url.substringBefore('?').substringAfterLast('.').lowercase() in setOf("mp4", "webm") }
        val fileUrl = remoteMediaUrl(post.fileUrl)
        if (fileUrl != null && playable.none { it.url == fileUrl })
            listOf(MediaVariant(fileUrl, post.fileExtension, null, post.width, post.height, null, "original")) + playable
        else playable
    }
    var selected by remember(post.id, qualityPixels) {
        val choice = if (qualityPixels == 0L) variants.indexOfFirst { it.role == "original" }.coerceAtLeast(0)
            else variants.indices.filter { variants[it].width != null && variants[it].height != null }
                .minByOrNull { index -> kotlin.math.abs(variants[index].width.toLongOrZero() * variants[index].height.toLongOrZero() - qualityPixels) } ?: 0
        mutableIntStateOf(choice)
    }
    val currentPositionCallback by rememberUpdatedState(onPosition)
    var qualityMenu by remember { mutableStateOf(false) }
    var failed by remember(post.id) { mutableStateOf(false) }
    var seekSeconds by remember(post.id) { mutableIntStateOf(0) }
    var seekEvent by remember(post.id) { mutableIntStateOf(0) }
    var lastSeekTime by remember(post.id) { mutableLongStateOf(0) }
    LaunchedEffect(seekEvent) { delay(900); seekSeconds = 0 }
    val player = remember(session.generation, post.id) {
        val resolving = ResolvingDataSource.Factory(OkHttpDataSource.Factory(MediaHttp.client)) { data ->
            data.buildUpon().setHttpRequestHeaders(session.config.headersForUrl(data.uri.toString())).build()
        }
        ExoPlayer.Builder(context.applicationContext).setMediaSourceFactory(DefaultMediaSourceFactory(resolving)).build().apply {
            volume = if (muted) 0f else 1f
            setAudioAttributes(AudioAttributes.DEFAULT, !muted)
            setHandleAudioBecomingNoisy(true)
            repeatMode = Player.REPEAT_MODE_ONE
        }
    }
    var autoplayPending by remember(player) { mutableStateOf(true) }
    DisposableEffect(player, lifecycle) {
        val listener = object : Player.Listener {
            override fun onPlayerError(error: PlaybackException) { failed = true }
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (isPlaying && !mayPresent()) player.pause()
                else if (isPlaying) PlaybackFocus.claim(player)
                else if (player.mediaItemCount > 0) currentPositionCallback(player.currentPosition)
            }
            override fun onPositionDiscontinuity(oldPosition: Player.PositionInfo, newPosition: Player.PositionInfo, reason: Int) {
                currentPositionCallback(newPosition.positionMs)
            }
            override fun onPlaybackStateChanged(state: Int) { if (state == Player.STATE_READY) failed = false }
        }
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_RESUME -> if (autoplayPending && mayPresent() && player.mediaItemCount > 0) { autoplayPending = false; player.play() }
                Lifecycle.Event.ON_PAUSE, Lifecycle.Event.ON_STOP -> { if (player.mediaItemCount > 0) currentPositionCallback(player.currentPosition); player.pause() }
                else -> Unit
            }
        }
        player.addListener(listener)
        lifecycle.addObserver(observer)
        onDispose { if (player.mediaItemCount > 0) currentPositionCallback(player.currentPosition); lifecycle.removeObserver(observer); player.removeListener(listener); PlaybackFocus.release(player); player.release() }
    }
    LaunchedEffect(player, selected, presentation.allowed) {
        if (!mayPresent()) {
            if (player.mediaItemCount > 0) currentPositionCallback(player.currentPosition)
            player.pause()
            return@LaunchedEffect
        }
        val variant = variants.getOrNull(selected) ?: return@LaunchedEffect
        if (player.currentMediaItem?.localConfiguration?.uri?.toString() == variant.url) return@LaunchedEffect
        val position = if (player.mediaItemCount > 0) player.currentPosition else initialPosition
        val play = if (player.mediaItemCount > 0) player.playWhenReady else lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)
        if (play) autoplayPending = false
        failed = false
        player.setMediaItem(MediaItem.fromUri(variant.url), position)
        player.prepare()
        player.playWhenReady = play
    }
    LaunchedEffect(player, muted) {
        player.volume = if (muted) 0f else 1f
        player.setAudioAttributes(AudioAttributes.DEFAULT, !muted)
        player.setHandleAudioBecomingNoisy(true)
    }
    Column(modifier) {
        Box(Modifier.fillMaxWidth().weight(1f)) {
            AndroidView(factory = { viewContext -> PlayerView(viewContext).apply {
                this.player = player
                tag = "post_video_view"
                val detector = GestureDetector(viewContext, object : GestureDetector.SimpleOnGestureListener() {
                    override fun onDown(event: MotionEvent) = true
                    override fun onSingleTapConfirmed(event: MotionEvent): Boolean { performClick(); return true }
                    override fun onDoubleTap(event: MotionEvent): Boolean {
                        val seconds = if (event.x < width / 2f) -10 else 10
                        val target = videoSeekTarget(player.currentPosition, player.duration, seconds * 1000L)
                        if (target != player.currentPosition) {
                            player.seekTo(target)
                            val now = SystemClock.uptimeMillis()
                            seekSeconds = if (now - lastSeekTime < 900 && (seekSeconds > 0) == (seconds > 0)) seekSeconds + seconds else seconds
                            lastSeekTime = now
                            seekEvent++
                        }
                        return true
                    }
                })
                setOnTouchListener { _, event -> detector.onTouchEvent(event); true }
            } }, onRelease = { it.setOnTouchListener(null); it.player = null }, modifier = Modifier.fillMaxSize().testTag("post_video_surface"))
            SeekFeedback(seekSeconds, Modifier.align(if (seekSeconds < 0) Alignment.CenterStart else Alignment.CenterEnd).padding(24.dp))
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            TextButton(onClick = { onMuted(!muted) }) { Text(stringResource(if (muted) R.string.media_unmute else R.string.media_mute)) }
            Box {
                TextButton(onClick = { qualityMenu = true }) { Text(stringResource(R.string.media_quality)) }
                DropdownMenu(expanded = qualityMenu, onDismissRequest = { qualityMenu = false }) {
                    variants.forEachIndexed { index, variant ->
                        DropdownMenuItem(text = { Text(qualityLabel(variant)) }, onClick = { selected = index; qualityMenu = false })
                    }
                }
            }
        }
        if (failed) Text(stringResource(R.string.media_failed), Modifier.padding(12.dp), color = MaterialTheme.colorScheme.error)
    }
}

@Composable
private fun SeekFeedback(seconds: Int, modifier: Modifier) {
    AnimatedVisibility(visible = seconds != 0, modifier = modifier) {
        Surface(shape = MaterialTheme.shapes.extraLarge, color = MaterialTheme.colorScheme.inverseSurface) {
            Text(appPluralStringResource(R.plurals.media_seek_seconds, kotlin.math.abs(seconds), seconds), Modifier.padding(16.dp), color = MaterialTheme.colorScheme.inverseOnSurface)
        }
    }
}

@Composable
private fun qualityLabel(variant: MediaVariant): String {
    val width = variant.width
    val height = variant.height
    val size = if (variant.role == "original") stringResource(R.string.media_source)
        else if (width != null && height != null) stringResource(R.string.media_resolution, width, height)
        else stringResource(R.string.media_variant)
    val format = listOfNotNull(variant.container, variant.codec).joinToString(" / ").uppercase()
    return stringResource(R.string.media_quality_container, size, format)
}

private fun Int?.toLongOrZero(): Long = this?.toLong() ?: 0L

/** Media3 callbacks and all callers run on the main looper. */
private object PlaybackFocus {
    private var active: ExoPlayer? = null
    fun claim(player: ExoPlayer) {
        if (active === player) return
        val previous = active
        active = player
        previous?.pause()
    }
    fun release(player: ExoPlayer) { if (active === player) active = null }
}
