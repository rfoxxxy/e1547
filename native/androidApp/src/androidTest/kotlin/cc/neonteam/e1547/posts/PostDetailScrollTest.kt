package cc.neonteam.e1547.posts

import android.view.View
import android.view.ViewGroup
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.unit.dp
import androidx.media3.common.Player
import androidx.media3.ui.PlayerView
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.identity.IdentitySecrets
import cc.neonteam.e1547.core.storage.IdentitySummary
import cc.neonteam.e1547.feature.posts.DetailPage
import cc.neonteam.e1547.probe.*
import cc.neonteam.e1547.theme.E1547Theme
import e1547.api.ApiPost
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class PostDetailScrollTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun imageScrollsWithThePageAndFullscreenRestoresTheReadingPosition() {
        val bytes = compose.activity.assets.open("media/sample.jpg").use { it.readBytes() }
        val sessions = ApiSessionProvider()
        val full = mutableStateOf(false)
        LoopbackServer { ProbeResponse(bytes, "image/jpeg") }.use { server ->
            try {
                val session = sessions.replace(IdentitySummary("scroll", server.baseUrl, "", 0), IdentitySecrets())
                val source = "https://example.invalid/source-at-the-end"
                val post = ApiPost(41, null, "${server.baseUrl}/image.jpg", emptyList(), width = 640, height = 480,
                    fileExtension = "jpg", description = (1..40).joinToString("\n\n") { "Description paragraph $it" }, sources = listOf(source))
                show(post, session, full)
                compose.waitUntil(10_000) { compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsProperties.ProgressBarRangeInfo)).fetchSemanticsNodes().isEmpty() }
                compose.onNodeWithContentDescription("Open post 41").assertIsDisplayed()
                val media = compose.onNodeWithTag("post_detail_media")
                val top = media.getUnclippedBoundsInRoot().top
                media.performTouchInput { swipeUp(startY = height * 0.8f, endY = height * 0.35f, durationMillis = 1_000) }
                val scrolledTop = media.getUnclippedBoundsInRoot().top
                assertTrue("Dragging the image must scroll the entire page", scrolledTop < top - 20.dp)
                compose.onNodeWithText("Fullscreen").performClick()
                compose.waitUntil(5_000) { full.value }
                compose.onNodeWithText("Description").assertDoesNotExist()
                assertTrue(media.getUnclippedBoundsInRoot().top >= top - 1.dp)
                compose.onNodeWithText("Exit fullscreen").performClick()
                compose.waitUntil(5_000) { !full.value }
                assertEquals(scrolledTop.value, media.getUnclippedBoundsInRoot().top.value, 1f)
                // The long description folds; unfold it so the source still sits far below the media.
                compose.onNodeWithText("Show more").performScrollTo().performClick()
                compose.onNodeWithText(source).performScrollTo().assertIsDisplayed()
                media.assertIsNotDisplayed()
                compose.onNodeWithText("Sources").assertIsDisplayed()
            } finally { sessions.invalidate() }
        }
    }

    @Test fun videoOwnerAndPausedPositionSurviveFullscreenWithinTheScrollablePage() {
        val bytes = compose.activity.assets.open("media/sample.mp4").use { it.readBytes() }
        val sessions = ApiSessionProvider()
        val full = mutableStateOf(false)
        LoopbackServer { ProbeResponse(bytes, "video/mp4") }.use { server ->
            try {
                val session = sessions.replace(IdentitySummary("video-scroll", server.baseUrl, "", 0), IdentitySecrets())
                val post = ApiPost(42, null, "${server.baseUrl}/sample.mp4", emptyList(), width = 320, height = 240,
                    fileExtension = "mp4", description = "Saved description\n\n".repeat(40))
                show(post, session, full)
                compose.waitUntil(15_000) {
                    var ready = false
                    compose.runOnUiThread { ready = findPlayer(compose.activity.window.decorView)?.player?.playbackState == Player.STATE_READY }
                    ready
                }
                lateinit var original: Player
                compose.runOnIdle { original = requireNotNull(findPlayer(compose.activity.window.decorView)?.player); original.pause(); original.seekTo(500) }
                compose.onNodeWithText("Fullscreen").performClick()
                compose.waitUntil(5_000) { full.value }
                compose.runOnIdle { assertSame(original, findPlayer(compose.activity.window.decorView)?.player); assertFalse(original.playWhenReady); assertTrue(original.currentPosition >= 400) }
                compose.onNodeWithText("Exit fullscreen").performClick()
                compose.waitUntil(5_000) { !full.value }
                compose.runOnIdle { assertSame(original, findPlayer(compose.activity.window.decorView)?.player); assertFalse(original.playWhenReady); assertTrue(original.currentPosition >= 400) }
            } finally { sessions.invalidate() }
        }
    }

    private fun show(post: ApiPost, session: NativeSession, full: MutableState<Boolean>) {
        compose.runOnUiThread { compose.activity.setContent { E1547Theme {
            Box(Modifier.fillMaxSize().safeDrawingPadding()) {
                DetailPage(post, session, current = true, fullscreen = full.value, chrome = true, muted = true, onMuted = {},
                    qualityPixels = 0, initialPosition = 0, onPosition = {}, hidden = false, rulesLoading = false, onAllow = {},
                    onFullscreen = { full.value = !full.value }, onChrome = {}, onOpenPost = {}, onSearch = {}, onOpenLink = {},
                    rules = emptyList(), actionContent = {}, onEdit = {}, onTagInfo = {}, onReport = {})
            }
        } } }
    }
    private fun findPlayer(view: View): PlayerView? {
        if (view is PlayerView && view.tag == "post_video_view") return view
        if (view is ViewGroup) for (index in 0 until view.childCount) findPlayer(view.getChildAt(index))?.let { return it }
        return null
    }
}
