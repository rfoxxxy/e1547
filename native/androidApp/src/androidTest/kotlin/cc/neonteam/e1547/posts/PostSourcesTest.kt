package cc.neonteam.e1547.posts

import android.content.ClipData
import android.content.ClipboardManager
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import cc.neonteam.e1547.feature.posts.PostSources
import cc.neonteam.e1547.probe.MediaProbeActivity
import cc.neonteam.e1547.theme.E1547Theme
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class PostSourcesTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()
    @Test fun duplicateSourcesKeepOpenAndLongPressCopiesTheExactSelectedString() {
        val url = "https://example.invalid/art/42?ref=a%2Fb&ref=two#日本語"
        val other = "https://example.invalid/other?literal=%23tag"
        val opaque = "source note: 日本語 [not a web URL]"
        val opened = mutableListOf<String>()
        val clipboard = compose.activity.getSystemService(ClipboardManager::class.java)
        compose.runOnUiThread { compose.activity.setContent { E1547Theme {
            Box(Modifier.fillMaxSize().safeDrawingPadding()) { PostSources(listOf(url, url, other, opaque), opened::add) }
        } } }
        compose.onAllNodesWithText(url).assertCountEquals(2)
        compose.onAllNodesWithText(url)[0].performClick()
        compose.runOnIdle { assertEquals(listOf(url), opened); clipboard.setPrimaryClip(ClipData.newPlainText("seed", "before-copy")) }
        compose.onAllNodesWithText(url)[1].performTouchInput { longClick() }
        compose.onNodeWithText("Copy link").performClick()
        compose.runOnIdle { assertEquals(url, clipboard.primaryClip?.getItemAt(0)?.text?.toString()); assertEquals(listOf(url), opened) }
        compose.onNodeWithText(other).performTouchInput { longClick() }
        compose.onNodeWithText("Open link").performClick()
        compose.runOnIdle { assertEquals(listOf(url, other), opened) }
        compose.onNodeWithText(opaque).performTouchInput { longClick() }
        compose.onNodeWithText("Open link").assertIsNotEnabled()
        compose.onNodeWithText("Copy link").performClick()
        compose.runOnIdle { assertEquals(opaque, clipboard.primaryClip?.getItemAt(0)?.text?.toString()); assertEquals(listOf(url, other), opened) }
    }
}
