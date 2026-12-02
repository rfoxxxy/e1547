package cc.neonteam.e1547.history

import androidx.activity.compose.setContent
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.core.storage.HistoryDescription
import cc.neonteam.e1547.feature.history.HistoryDescriptionDialog
import cc.neonteam.e1547.feature.history.HistoryDescriptionState
import cc.neonteam.e1547.probe.MediaProbeActivity
import cc.neonteam.e1547.theme.E1547Theme
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class HistoryDescriptionTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun shortDescriptionWrapsWhileLongDescriptionScrollsAboveClose() {
        val body = mutableStateOf("Short description")
        compose.runOnUiThread { compose.activity.setContent { E1547Theme {
            HistoryDescriptionDialog(HistoryDescriptionState(42, entry = HistoryDescription(42,
                "https://example.invalid/posts/42", "Stored title", body.value)), null, null, {}, {}, {})
        } } }
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Short description").fetchSemanticsNodes().isNotEmpty() }
        val textBottom = compose.onNodeWithText("Short description").getUnclippedBoundsInRoot().bottom
        val closeTop = compose.onNodeWithText("Close").getUnclippedBoundsInRoot().top
        assertTrue("Short text must not leave a full-window empty scroll area", closeTop - textBottom < 64.dp)
        compose.runOnIdle { body.value = (1..80).joinToString("\n\n") { "Stored paragraph $it" } + "\n\nEnd of saved description" }
        compose.waitUntil(5_000) { compose.onAllNodesWithText("End of saved description").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Close").assertIsDisplayed()
        compose.onNodeWithText("End of saved description").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Close").assertIsDisplayed()
    }

    @Test fun explicitDescriptionRendersStoredDTextPastPreviewAndOpensTheEntry() {
        val showing = mutableStateOf(true)
        var opened: String? = null
        val link = "https://example.invalid/posts/42"
        val body = "[b]${"A".repeat(400)}[/b]\n\nStored description beyond preview"
        compose.runOnUiThread { compose.activity.setContent { E1547Theme {
            if (showing.value) HistoryDescriptionDialog(HistoryDescriptionState(42, entry = HistoryDescription(42, link, "Stored_title", body)),
                null, null, {}, { showing.value = false }, { opened = it })
        } } }
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Stored description beyond preview").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Stored description beyond preview").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Stored title").performClick()
        compose.runOnIdle { assertEquals(link, opened) }
        compose.onNodeWithText("Close").performClick()
        compose.onNodeWithText("Stored title").assertDoesNotExist()
    }
}
