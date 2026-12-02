package cc.neonteam.e1547.media

import android.view.View
import android.view.ViewGroup
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.doubleClick
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.media3.common.Player
import androidx.media3.ui.PlayerView
import androidx.test.platform.app.InstrumentationRegistry
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.identity.IdentitySecrets
import cc.neonteam.e1547.core.media.PostVideo
import cc.neonteam.e1547.core.storage.IdentitySummary
import cc.neonteam.e1547.probe.*
import cc.neonteam.e1547.theme.E1547Theme
import e1547.api.ApiPost
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class PostVideoTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()
    @Test fun productPlayerLoopsKeepsFullscreenOwnerAndPausesWhenBackgrounded() {
        val bytes = compose.activity.assets.open("media/sample.mp4").use { it.readBytes() }
        val sessions = ApiSessionProvider()
        val full = mutableStateOf(false)
        val visible = mutableStateOf(true)
        LoopbackServer { ProbeResponse(bytes, "video/mp4") }.use { server ->
            try {
                val session = sessions.replace(IdentitySummary("fixture", server.baseUrl, "", 0), IdentitySecrets())
                val post = ApiPost(41, null, "${server.baseUrl}/sample.mp4", emptyList(), width = 320, height = 240, fileExtension = "mp4")
                compose.runOnUiThread { compose.activity.setContent { E1547Theme {
                    if (visible.value) PostVideo(post, session, muted = true, onMuted = {},
                        modifier = Modifier.fillMaxWidth().height(if (full.value) 580.dp else 260.dp))
                } } }
                val current = AtomicReference<Player>()
                compose.waitUntil(15_000) {
                    compose.runOnUiThread { current.set(findPlayer(compose.activity.window.decorView)?.player) }
                    current.get()?.let { player ->
                        var ready = false
                        compose.runOnUiThread { ready = player.playbackState == Player.STATE_READY && player.duration > 0 && player.isPlaying }
                        ready
                    } ?: false
                }
                val original = requireNotNull(current.get())
                val repeated = AtomicBoolean(false)
                compose.runOnIdle {
                    assertEquals(Player.REPEAT_MODE_ONE, original.repeatMode)
                    original.addListener(object : Player.Listener {
                        override fun onMediaItemTransition(mediaItem: androidx.media3.common.MediaItem?, reason: Int) {
                            if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_REPEAT) repeated.set(true)
                        }
                    })
                    original.seekTo((original.duration - 100).coerceAtLeast(0))
                }
                compose.waitUntil(10_000) { repeated.get() }
                compose.runOnIdle { original.pause(); original.seekTo(500) }
                compose.onNodeWithTag("post_video_surface").performTouchInput { doubleClick(Offset(width * 0.15f, height * 0.2f), delayMillis = 120) }
                compose.runOnIdle { assertEquals(0L, original.currentPosition); original.seekTo(500) }
                compose.onNodeWithTag("post_video_surface").performTouchInput { doubleClick(Offset(width * 0.85f, height * 0.2f), delayMillis = 120) }
                compose.runOnIdle {
                    // Media3 clamps an end seek to the final playable instant (1999ms for this 2000ms fixture).
                    assertTrue(original.currentPosition in (original.duration - 1)..original.duration)
                    original.seekTo(500); full.value = true
                }
                compose.waitForIdle()
                compose.runOnIdle { assertSame(original, findPlayer(compose.activity.window.decorView)?.player); assertTrue(original.currentPosition >= 400); original.play() }
                compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
                InstrumentationRegistry.getInstrumentation().runOnMainSync { assertFalse(original.isPlaying); assertFalse(original.playWhenReady) }
                compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
                compose.runOnIdle { assertFalse(original.playWhenReady); visible.value = false }
                compose.waitForIdle()
                compose.runOnIdle { assertNull(findPlayer(compose.activity.window.decorView)) }
            } finally { sessions.invalidate() }
        }
    }
    @Test fun lockedCompositionDoesNotRequestOrPlayMediaAndKeepsItsOwnerAndPosition() {
        val bytes = compose.activity.assets.open("media/sample.mp4").use { it.readBytes() }
        val sessions = ApiSessionProvider(); val allowed = AtomicBoolean(false); val visible = mutableStateOf(false)
        val requests = java.util.concurrent.atomic.AtomicInteger(); val saved = java.util.concurrent.atomic.AtomicLong(-1)
        LoopbackServer { requests.incrementAndGet(); ProbeResponse(bytes, "video/mp4") }.use { server ->
            try {
                val session = sessions.replace(IdentitySummary("fixture", server.baseUrl, "", 0), IdentitySecrets())
                val post = ApiPost(41, null, "${server.baseUrl}/locked.mp4", emptyList(), width = 320, height = 240, fileExtension = "mp4")
                compose.runOnUiThread { compose.activity.setContent { E1547Theme {
                    androidx.compose.runtime.CompositionLocalProvider(cc.neonteam.e1547.ui.navigation.LocalPresentationGate provides
                        cc.neonteam.e1547.ui.navigation.PresentationGate(visible.value) { allowed.get() }) {
                        PostVideo(post, session, muted = true, onMuted = {}, initialPosition = 500, onPosition = { saved.set(it) }, modifier = Modifier.fillMaxWidth().height(260.dp))
                    }
                } } }
                compose.waitForIdle()
                lateinit var original: Player
                compose.runOnIdle { original = requireNotNull(findPlayer(compose.activity.window.decorView)?.player); assertEquals(Player.STATE_IDLE, original.playbackState); assertFalse(original.playWhenReady) }
                assertEquals(0, requests.get()); assertEquals(-1L, saved.get())
                compose.runOnIdle { allowed.set(true); visible.value = true }
                compose.waitUntil(15_000) { var playing = false; compose.runOnUiThread { playing = original.isPlaying }; playing }
                compose.runOnIdle { allowed.set(false); visible.value = false }
                compose.waitForIdle()
                compose.runOnIdle {
                    assertSame(original, findPlayer(compose.activity.window.decorView)?.player)
                    assertFalse(original.isPlaying); assertFalse(original.playWhenReady); assertTrue(saved.get() >= 400)
                    original.play() // A late play request cannot bypass the current synchronous privacy gate.
                }
                compose.waitUntil(5_000) { var paused = false; compose.runOnUiThread { paused = !original.playWhenReady }; paused }
                compose.runOnIdle { allowed.set(true); visible.value = true }
                compose.waitForIdle()
                compose.runOnIdle { assertSame(original, findPlayer(compose.activity.window.decorView)?.player); assertFalse(original.playWhenReady); assertTrue(original.currentPosition >= 400) }
            } finally { sessions.invalidate() }
        }
    }
    private fun findPlayer(view: View): PlayerView? {
        if (view is PlayerView && view.tag == "post_video_view") return view
        if (view is ViewGroup) for (index in 0 until view.childCount) findPlayer(view.getChildAt(index))?.let { return it }
        return null
    }
}
