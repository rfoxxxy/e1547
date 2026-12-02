package cc.neonteam.e1547.history

import android.content.ContextWrapper
import android.content.Intent
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.identity.*
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.history.*
import cc.neonteam.e1547.probe.MediaProbeActivity
import cc.neonteam.e1547.theme.E1547Theme
import java.io.File
import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class HistoryManagementTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun descriptionShareReopenFiltersAndSelectedRemovalUseStoredEntries() = withHistory { db, owner ->
        rowAction("Stored post", "Description")
        compose.onNodeWithText("Full stored description beyond preview").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Close").assertIsDisplayed().performClick()
        rowAction("Stored post", "Share")
        val chooser = requireNotNull(shared)
        assertEquals(Intent.ACTION_CHOOSER, chooser.action)
        @Suppress("DEPRECATION") val send = requireNotNull(chooser.getParcelableExtra<Intent>(Intent.EXTRA_INTENT))
        assertEquals(Intent.ACTION_SEND, send.action); assertEquals("text/plain", send.type)
        assertEquals("https://history.invalid/posts/42", send.getStringExtra(Intent.EXTRA_TEXT))
        compose.onNodeWithText("Stored search").performClick()
        assertEquals("https://history.invalid/posts?tags=cat%20rating%3As", opened)
        compose.onNodeWithContentDescription("History filters").performClick()
        compose.onNodeWithText("Description contains").performTextReplacement("beyond preview")
        compose.onNodeWithContentDescription("History filters").performClick()
        awaitAbsent("Stored search"); awaitAbsent("Stored pool")
        compose.onNodeWithText("Stored post").assertExists()
        compose.onNodeWithContentDescription("History filters").performClick()
        compose.onNodeWithText("Description contains").performTextReplacement("")
        compose.onNodeWithText("Searches").performScrollTo().performClick()
        compose.onNodeWithText("Pools").performScrollTo().performClick()
        compose.onNodeWithContentDescription("History filters").performClick()
        awaitAbsent("Stored search"); awaitAbsent("Stored pool")
        compose.onNodeWithText("Stored post").assertExists()
        compose.onAllNodesWithContentDescription("History actions")[0].performClick()
        compose.onNodeWithText("Select all shown").performClick()
        compose.onNodeWithText("Remove 2 selected").performClick()
        awaitRows { db.history().all(owner).map { it.title }.toSet() == setOf("Stored search", "Stored pool") }
        assertEquals(1, db.history().all("other").size)
        compose.onNodeWithContentDescription("History filters").performClick()
        compose.onNodeWithText("Searches").performScrollTo().performClick()
        compose.onNodeWithText("Pools").performScrollTo().performClick()
        compose.onNodeWithContentDescription("History filters").performClick()
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Stored search").fetchSemanticsNodes().isNotEmpty() }
        rowAction("Stored search", "Remove")
        awaitRows { db.history().all(owner).map { it.title } == listOf("Stored pool") }
        compose.onAllNodesWithContentDescription("History actions")[0].performClick()
        compose.onNodeWithText("Clear history").performClick()
        compose.onNodeWithText("Cancel").performClick()
        assertEquals(1, db.history().all(owner).size)
        compose.onAllNodesWithContentDescription("History actions")[0].performClick()
        compose.onNodeWithText("Clear history").performClick()
        compose.onNodeWithText("Remove").performClick()
        awaitRows { db.history().all(owner).isEmpty() }
        assertEquals(1, db.history().all("other").size)
    }

    @Test fun datePickerAndSettingsChangeActualHistoryCriteriaAndPreferences() = withHistory { db, owner ->
        compose.onNodeWithContentDescription("History filters").performClick()
        compose.onNodeWithText("Choose date").performScrollTo().performClick()
        compose.onNodeWithContentDescription("Switch to text input mode").performClick()
        compose.onNodeWithContentDescription("Date, MM/DD/YYYY").performTextReplacement("10192026")
        compose.onNodeWithText("Done").performClick()
        compose.onNodeWithContentDescription("History filters").performClick()
        awaitAbsent("Older post")
        compose.onNodeWithText("Stored post").assertExists()
        compose.onNodeWithContentDescription("History filters").performClick()
        compose.onNodeWithText("All dates").performScrollTo().performClick()
        compose.onNodeWithContentDescription("History filters").performClick()
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Older post").fetchSemanticsNodes().isNotEmpty() }
        compose.onAllNodesWithContentDescription("History actions")[0].performClick()
        compose.onNodeWithText("Settings").performClick()
        compose.onNode(isToggleable() and hasAnyAncestor(hasText("Record history"))).performClick()
        awaitRows { db.identities().preferences(owner)?.writeHistory == false }
        compose.onNode(isToggleable() and hasAnyAncestor(hasText("Keep up to 5,000 entries from the last 90 days"))).performClick()
        compose.onNodeWithText("Entries older than 90 days and entries beyond the newest 5,000 will be removed automatically.").assertIsDisplayed()
        compose.onNodeWithText("Cancel").performClick()
        assertFalse(requireNotNull(db.identities().preferences(owner)).trimHistory)
        compose.onNode(isToggleable() and hasAnyAncestor(hasText("Keep up to 5,000 entries from the last 90 days"))).performClick()
        compose.onAllNodesWithText("Done").onLast().performClick()
        awaitRows { db.identities().preferences(owner)?.trimHistory == true }
        compose.onNodeWithText("Done").performClick()
        assertTrue(requireNotNull(db.identities().preferences("other")).writeHistory)
        assertFalse(requireNotNull(db.identities().preferences("other")).trimHistory)
    }

    private var shared: Intent? = null
    private var opened: String? = null
    private fun rowAction(title: String, action: String) {
        compose.onNode(hasContentDescription("History actions") and hasAnyAncestor(hasText(title))).performClick()
        compose.onNodeWithText(action).performClick()
    }
    private fun awaitAbsent(title: String) = compose.waitUntil(10_000) { compose.onAllNodesWithText(title).fetchSemanticsNodes().isEmpty() }
    private fun awaitRows(predicate: suspend () -> Boolean) = compose.waitUntil(10_000) { runBlocking { predicate() } }

    private fun withHistory(block: suspend (AppDatabase, String) -> Unit): Unit = runBlocking {
        val context = compose.activity
        val name = "history-ui-${UUID.randomUUID()}"
        val db = AppDatabase.open(context, "$name.db")
        val file = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
        val sessions = ApiSessionProvider()
        val identities = IdentityRepository(db.identities(), SecretVault(), globals)
        val shareContext = object : ContextWrapper(context) { override fun startActivity(intent: Intent) { shared = intent } }
        try {
            for (owner in listOf(name, "other")) db.identities().create(IdentityRecord(owner, "https://history.invalid", owner, byteArrayOf(1)), AccountPreferences(owner))
            val today = LocalDate.of(2026, 10, 19).atTime(12, 0).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
            val entries = listOf(
                HistoryRecord(identityId = name, visitedAt = today, link = "https://history.invalid/posts/42", title = "Stored post",
                    subtitle = "[b]${"A".repeat(400)}[/b]\n\nFull stored description beyond preview", category = "ITEMS", type = "POSTS", thumbnails = "[]"),
                HistoryRecord(identityId = name, visitedAt = today - 1, link = "https://history.invalid/posts?tags=cat%20rating%3As", title = "Stored search",
                    subtitle = null, category = "SEARCHES", type = "POSTS", thumbnails = "[]"),
                HistoryRecord(identityId = name, visitedAt = today - 2, link = "https://history.invalid/pools/5", title = "Stored pool",
                    subtitle = "Pool description", category = "ITEMS", type = "POOLS", thumbnails = "[]"),
                HistoryRecord(identityId = name, visitedAt = today - 86_400_000, link = "https://history.invalid/posts/40", title = "Older post",
                    subtitle = null, category = "ITEMS", type = "POSTS", thumbnails = "[]"))
            entries.forEach { db.history().insert(it) }; db.history().insert(entries[0].copy(identityId = "other"))
            compose.runOnUiThread {
                context.viewModelStore.put("$name:history", HistoryViewModel(HistoryRepository(db), identities, sessions))
                context.setContent { E1547Theme { CompositionLocalProvider(LocalContext provides shareContext) {
                    Box(Modifier.fillMaxSize().safeDrawingPadding()) { HistoryScreen(name) { opened = it } }
                } } }
            }
            compose.waitUntil(10_000) { compose.onAllNodesWithText("Stored post").fetchSemanticsNodes().isNotEmpty() }
            block(db, name)
        } finally {
            compose.runOnUiThread { context.viewModelStore.clear(); sessions.invalidate() }
            scope.cancel(); scope.coroutineContext.job.join(); db.close(); context.deleteDatabase("$name.db"); file.delete()
        }
    }
}
