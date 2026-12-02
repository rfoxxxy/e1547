package cc.neonteam.e1547.probe

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import cc.neonteam.e1547.R

@Composable
fun VideoProbe(fixture: MediaFixture, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val player = remember(context, fixture) { ExoPlayer.Builder(context).build() }
    var status by remember(fixture) { mutableIntStateOf(R.string.probe_video_loading) }
    var renderedFrame by remember(fixture) { mutableStateOf(false) }

    DisposableEffect(player, lifecycle) {
        val listener = object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                status = when (playbackState) {
                    Player.STATE_READY -> R.string.probe_video_ready
                    Player.STATE_ENDED -> R.string.probe_video_finished
                    Player.STATE_BUFFERING -> R.string.probe_video_loading
                    else -> return // Keep the error visible when the player returns to IDLE.
                }
            }

            override fun onRenderedFirstFrame() { renderedFrame = true }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (isPlaying) status = R.string.probe_video_playing
                else if (player.playbackState == Player.STATE_READY) status = R.string.probe_video_ready
            }

            override fun onPlayerError(error: PlaybackException) {
                status = R.string.probe_video_failed
            }
        }
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) player.pause()
        }
        player.addListener(listener)
        lifecycle.addObserver(observer)
        player.setMediaItem(MediaItem.fromUri(fixture.assetUri))
        player.volume = 0f
        player.prepare()
        player.playWhenReady = lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)

        onDispose {
            lifecycle.removeObserver(observer)
            player.removeListener(listener)
            player.release()
        }
    }

    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        AndroidView(
            factory = { viewContext -> PlayerView(viewContext).apply { this.player = player } },
            modifier = Modifier.fillMaxWidth().weight(1f).testTag("video_surface"),
            onRelease = { it.player = null },
        )
        Text(
            stringResource(status),
            style = MaterialTheme.typography.bodyMedium,
            modifier = Modifier.padding(12.dp).testTag("video_status"),
        )
        if (renderedFrame) {
            Text(
                stringResource(R.string.probe_video_rendered),
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(bottom = 12.dp).testTag("video_frame_rendered"),
            )
        }
    }
}
