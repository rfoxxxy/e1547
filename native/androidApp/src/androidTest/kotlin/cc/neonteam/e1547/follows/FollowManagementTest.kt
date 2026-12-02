package cc.neonteam.e1547.follows

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.identity.*
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.follows.*
import cc.neonteam.e1547.probe.*
import cc.neonteam.e1547.theme.E1547Theme
import java.io.File
import java.util.UUID
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class FollowManagementTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()
    private val restoration by lazy { StateRestorationTester(compose) }

    @Test fun selectionConvertsOnlyChosenRowsPreservesMetadataAndSupportsReadDeleteAndBack() = withFollows { db, owner, bookmarks, _ ->
        val dao = db.savedExpressions()
        compose.onNodeWithText("First saved query").performTouchInput { longClick() }
        compose.onNodeWithText("Second saved query").performClick()
        compose.onNodeWithText("2 selected").assertIsDisplayed()
        selectedAction("Mark read")
        awaitRows { dao.all(owner).filter { it.expression != "bird" }.all { it.unseen == 0 } }
        assertEquals(4, dao.find(owner, "bird")?.unseen)
        compose.onNodeWithText("First saved query").performTouchInput { longClick() }
        compose.onNodeWithText("Second saved query").performClick()
        selectedAction("Bookmarks")
        awaitRows { dao.all(owner).count { it.type == SavedExpressionType.BOOKMARK } == 2 }
        assertEquals(SavedExpressionType.UPDATE, dao.find(owner, "bird")?.type)
        val first = requireNotNull(dao.find(owner, "cat rating:s"))
        assertEquals("First saved query", first.title); assertEquals("kitty", first.alias); assertEquals(100L, first.latest)
        assertEquals(SavedExpressionType.NOTIFY, dao.find("other", "cat rating:s")?.type)
        compose.runOnIdle { bookmarks.value = true }
        compose.waitUntil(5_000) { compose.onAllNodesWithText("First saved query").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("First saved query").performTouchInput { longClick() }
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        compose.onNodeWithText("1 selected").assertDoesNotExist()
        compose.onAllNodesWithContentDescription("Subscription actions")[0].performClick()
        compose.onNodeWithText("Select all shown").performClick()
        compose.onNodeWithText("2 selected").assertIsDisplayed()
        selectedAction("Subscribe")
        awaitRows { dao.all(owner).all { it.type == SavedExpressionType.UPDATE } }
        compose.runOnIdle { bookmarks.value = false }
        compose.waitUntil(5_000) { compose.onAllNodesWithText("First saved query").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("First saved query").performTouchInput { longClick() }
        compose.onNodeWithText("Second saved query").performClick()
        selectedAction("Notify")
        awaitRows { dao.all(owner).count { it.type == SavedExpressionType.NOTIFY } == 2 }
        compose.onNodeWithText("First saved query").performTouchInput { longClick() }
        compose.onNodeWithText("Second saved query").performClick()
        selectedAction("Remove")
        awaitRows { dao.all(owner).map { it.expression } == listOf("bird") }
        assertEquals(1, dao.all("other").size)
    }

    @Test fun editorRenamesConvertsReopensExactQueryAndBulkListsPreserveUnchangedRows() = withFollows { db, owner, bookmarks, _ ->
        val dao = db.savedExpressions()
        val originalId = requireNotNull(dao.find(owner, "cat rating:s")).id
        compose.onNode(hasContentDescription("Subscription actions") and hasAnyAncestor(hasText("First saved query"))).performClick()
        compose.onNodeWithText("Edit").performClick()
        compose.onNodeWithText("Title").performTextReplacement("Renamed compound query")
        restoration.emulateSavedInstanceStateRestore()
        compose.onNodeWithText("Title").assertTextContains("Renamed compound query")
        compose.onNodeWithText("Update behavior: Notify").performClick()
        compose.onNodeWithText("Bookmarks").performClick()
        compose.onNodeWithText("Save").assertIsDisplayed().performClick()
        try { awaitRows { dao.find(owner, "cat rating:s")?.title == "Renamed compound query" } }
        catch (error: Throwable) { throw AssertionError("Stored rows=${dao.all(owner)}\n${compose.onRoot().printToString()}", error) }
        assertEquals(originalId, dao.find(owner, "cat rating:s")?.id)
        compose.runOnIdle { bookmarks.value = true }
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Renamed compound query").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Renamed compound query").performClick()
        assertEquals("cat rating:s", opened)
        compose.onAllNodesWithContentDescription("Subscription actions")[0].performClick()
        compose.onNodeWithText("Edit lists").performClick()
        compose.onNodeWithText("Notify").performTextReplacement("")
        // Short screens compose later list fields only after scrolling, as a user would.
        compose.onNode(hasScrollToIndexAction() and hasAnyAncestor(isDialog())).performScrollToNode(hasText("Subscribe"))
        compose.onNodeWithText("Subscribe").performTextReplacement("bird\nwolf score:>10")
        compose.onNode(hasScrollToIndexAction() and hasAnyAncestor(isDialog())).performScrollToNode(hasText("Bookmarks"))
        compose.onNodeWithText("Bookmarks").performTextReplacement("cat rating:s\npool:123")
        compose.onNodeWithText("Save").performClick()
        awaitRows { dao.all(owner).map { it.expression }.toSet() == setOf("bird", "wolf score:>10", "cat rating:s", "pool:123") }
        val first = requireNotNull(dao.find(owner, "cat rating:s"))
        assertEquals("Renamed compound query", first.title); assertEquals("kitty", first.alias); assertEquals(100L, first.latest)
        assertEquals(SavedExpressionType.UPDATE, dao.find(owner, "wolf score:>10")?.type)
        assertEquals(SavedExpressionType.BOOKMARK, dao.find(owner, "pool:123")?.type)
    }

    @Test fun emptyUnseenFallbackAndBookmarksPreserveTheUnseenFirstPreference() = withFollows { db, owner, bookmarks, globals ->
        val dao = db.savedExpressions()
        compose.onNodeWithText("Unseen first").performClick()
        awaitRows { globals.settings.first().unseenFollowsOnly }
        compose.onAllNodesWithContentDescription("Subscription actions")[0].performClick()
        compose.onNodeWithText("Mark all read").performClick()
        awaitRows { dao.all(owner).all { it.unseen == 0 } }
        compose.onNodeWithText("First saved query").assertExists()
        compose.onNodeWithText("Unseen first").assertIsSelected()
        assertTrue(globals.settings.first().unseenFollowsOnly)
        dao.save(SavedExpressionRecord(identityId = owner, expression = "pool:123", type = SavedExpressionType.BOOKMARK,
            title = "Read bookmark", updatedAt = System.currentTimeMillis()))
        compose.runOnIdle { bookmarks.value = true }
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Read bookmark").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Unseen first").assertDoesNotExist()
        assertTrue(globals.settings.first().unseenFollowsOnly)
        val bird = requireNotNull(dao.find(owner, "bird"))
        dao.commit(bird, bird.copy(unseen = 1))
        compose.runOnIdle { bookmarks.value = false }
        compose.waitUntil(5_000) { compose.onAllNodesWithText("First saved query").fetchSemanticsNodes().isEmpty() }
        compose.onNodeWithText("Birds").assertExists()
        assertTrue(globals.settings.first().unseenFollowsOnly)
    }

    private var opened: String? = null
    private fun selectedAction(text: String) {
        compose.onNodeWithContentDescription("Selected subscription actions").performClick()
        compose.onNodeWithText(text).performClick()
    }
    private fun awaitRows(predicate: suspend () -> Boolean) = compose.waitUntil(10_000) { runBlocking { predicate() } }

    private fun withFollows(block: suspend (AppDatabase, String, androidx.compose.runtime.MutableState<Boolean>, GlobalPreferences) -> Unit): Unit = runBlocking {
        val context = compose.activity
        val name = "follow-ui-${UUID.randomUUID()}"
        val db = AppDatabase.open(context, "$name.db")
        val file = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
        val sessions = ApiSessionProvider()
        val vault = SecretVault()
        val identities = IdentityRepository(db.identities(), vault, globals)
        val sync = FollowSync(db, identities)
        val bookmarks = mutableStateOf(false)
        LoopbackServer { ProbeResponse("{\"posts\":[]}".toByteArray()) }.use { server ->
            try {
                for (owner in listOf(name, "other")) db.identities().create(IdentityRecord(owner, server.baseUrl, owner,
                    vault.seal(owner, IdentitySecrets())), AccountPreferences(owner))
                for ((expression, title) in listOf("cat rating:s" to "First saved query", "dog rating:s" to "Second saved query", "bird" to "Birds")) {
                    db.savedExpressions().save(SavedExpressionRecord(identityId = name, expression = expression,
                        type = if (expression == "cat rating:s") SavedExpressionType.NOTIFY else SavedExpressionType.UPDATE,
                        title = title, alias = if (expression == "cat rating:s") "kitty" else null, latest = 100, unseen = 4, updatedAt = System.currentTimeMillis()))
                }
                db.savedExpressions().save(SavedExpressionRecord(identityId = "other", expression = "cat rating:s", type = SavedExpressionType.NOTIFY, unseen = 9))
                globals.unseenOnly(false)
                compose.runOnUiThread {
                    context.viewModelStore.put("$name:follows", FollowsViewModel(sessions, FollowRepository(db), sync, globals, identities))
                    context.findViewById<android.view.ViewGroup>(android.R.id.content).removeAllViews()
                }
                restoration.setContent { E1547Theme { Box(Modifier.fillMaxSize().safeDrawingPadding()) {
                    FollowsScreen(name, bookmarks.value, 1, {}, { opened = it }, {}, {}, {}, {}, {})
                } } }
                compose.waitUntil(10_000) { compose.onAllNodesWithText("First saved query").fetchSemanticsNodes().isNotEmpty() }
                block(db, name, bookmarks, globals)
            } finally {
                sync.cancel(name)
                compose.waitUntil(5_000) { sync.state.value[name]?.running != true }
                compose.runOnUiThread { context.viewModelStore.clear(); sessions.invalidate() }
                scope.cancel(); scope.coroutineContext.job.join(); db.close(); context.deleteDatabase("$name.db"); file.delete()
            }
        }
    }
}
