package cc.neonteam.e1547.probe

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.doubleClick
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.graphics.toPixelMap
import cc.neonteam.e1547.R
import org.junit.Rule
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertEquals
import org.junit.Test

class MediaUiProbeTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test
    fun telephotoOpensLargeImageAndReturnsToGrid() {
        openFixture(MediaFixture.LARGE_JPEG)
        compose.waitUntil(15_000) {
            compose.onAllNodesWithText(compose.activity.getString(R.string.probe_image_ready))
                .fetchSemanticsNodes().isNotEmpty()
        }
        val image = compose.onNodeWithTag("zoomable_image").assertIsDisplayed()
        val beforeZoom = image.captureToImage().toPixelMap()
        val close = compose.onNodeWithTag("close_viewer")
        val closeBeforeZoom = close.captureToImage().toPixelMap()
        image.performTouchInput { doubleClick(delayMillis = 120) }
        compose.waitForIdle()
        val afterZoom = image.captureToImage().toPixelMap()
        // A relative point in the static colour-bar fixture changes when the image actually zooms.
        assertNotEquals(
            beforeZoom[beforeZoom.width / 8, beforeZoom.height / 2],
            afterZoom[afterZoom.width / 8, afterZoom.height / 2],
        )
        val closeAfterZoom = close.captureToImage().toPixelMap()
        assertEquals(closeBeforeZoom.width, closeAfterZoom.width)
        assertEquals(closeBeforeZoom.height, closeAfterZoom.height)
        // Compare only the button's own bounds: semantics visibility alone cannot detect overdraw.
        val changedClosePixels = (0 until closeBeforeZoom.height).sumOf { y ->
            (0 until closeBeforeZoom.width).count { x -> closeBeforeZoom[x, y] != closeAfterZoom[x, y] }
        }
        assertEquals("Zoom must preserve the rendered Close button", 0, changedClosePixels)
        close.assertIsDisplayed().performClick()
        compose.onNodeWithTag("media_grid").assertIsDisplayed()
    }

    @Test
    fun media3RendersMp4AndWebmFrames() {
        listOf(MediaFixture.MP4, MediaFixture.WEBM).forEach { fixture ->
            openFixture(fixture)
            // Decoder + surface evidence: STATE_READY alone does not prove a frame was rendered.
            compose.waitUntil(20_000) {
                compose.onAllNodesWithTag("video_frame_rendered").fetchSemanticsNodes().isNotEmpty()
            }
            compose.onNodeWithTag("video_surface").assertIsDisplayed()
            compose.onNodeWithTag("close_viewer").performClick()
        }
    }

    private fun openFixture(fixture: MediaFixture) {
        compose.onNodeWithTag("media_grid").performScrollToNode(hasTestTag("fixture_${fixture.name}"))
        compose.onNodeWithTag("fixture_${fixture.name}").performClick()
        compose.onNodeWithTag("media_viewer").assertIsDisplayed()
    }
}
