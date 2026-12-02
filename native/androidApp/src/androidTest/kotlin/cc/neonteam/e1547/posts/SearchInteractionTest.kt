package cc.neonteam.e1547.posts

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.lifecycle.SavedStateHandle
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.identity.IdentityRepository
import cc.neonteam.e1547.core.identity.IdentitySecrets
import cc.neonteam.e1547.core.identity.SecretVault
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.probe.LoopbackServer
import cc.neonteam.e1547.probe.MediaProbeActivity
import cc.neonteam.e1547.probe.ProbeResponse
import cc.neonteam.e1547.theme.E1547Theme
import java.io.File
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class SearchInteractionTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun disclosureKeepsOneDraftAndOnlySearchCommitsStructuredEdits(): Unit = runBlocking {
        val context = compose.activity
        val name = "search-${UUID.randomUUID()}"
        val database = AppDatabase.open(context, "$name.db")
        val file = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
        val sessions = ApiSessionProvider()
        val postRepository = PostsRepository()
        val mutations = cc.neonteam.e1547.feature.posts.PostMutations(sessions, postRepository)
        val queries = CopyOnWriteArrayList<String>()
        lateinit var observedModel: PostsViewModel
        LoopbackServer { request ->
            val uri = android.net.Uri.parse(request.path)
            if (uri.path == "/posts.json") queries.add(uri.getQueryParameter("tags").orEmpty())
            ProbeResponse(if (uri.path == "/posts.json") "{\"posts\":[]}".toByteArray() else "[]".toByteArray())
        }.use { server ->
            try {
                database.identities().create(IdentityRecord(name, server.baseUrl, encryptedSecrets = byteArrayOf(1)), AccountPreferences(name))
                val repository = IdentityRepository(database.identities(), SecretVault(), globals)
                compose.runOnUiThread {
                    sessions.replace(IdentitySummary(name, server.baseUrl, "", 0), IdentitySecrets())
                    val model = PostsViewModel(sessions, repository, postRepository, globals, SavedStateHandle(), cc.neonteam.e1547.feature.follows.FollowRepository(database), cc.neonteam.e1547.feature.history.HistoryRepository(database), mutations,
                        cc.neonteam.e1547.feature.tasks.TaskRepository(database, globals, cc.neonteam.e1547.core.files.MediaExporter(context),
                            cc.neonteam.e1547.feature.tasks.TaskRunner(database, repository, globals, cc.neonteam.e1547.core.files.DownloadService(context), cc.neonteam.e1547.core.files.MediaExporter(context), cc.neonteam.e1547.feature.posts.PostWriteLocks(), sessions, postRepository),
                            cc.neonteam.e1547.feature.tasks.TaskScheduler(context)))
                    observedModel = model
                    context.viewModelStore.put("$name:search:cat score:>=20", model)
                    context.setContent { E1547Theme {
                        Box(Modifier.fillMaxSize().safeDrawingPadding()) {
                            PostsScreen(name, "search", "cat score:>=20", onOpenPost = {}, onChallenge = {})
                        }
                    } }
                }
                compose.waitUntil(10_000) { queries.contains("cat score:>=20") }
                compose.onNodeWithContentDescription("Show search filters").performClick()
                compose.onNodeWithText("Score range").performClick()
                compose.onNodeWithText("Between").performClick()
                compose.onNodeWithText("Value or range").performTextReplacement("5..25")
                compose.onNodeWithText("Save").performClick()
                compose.onNodeWithContentDescription("Return to tag input").performClick()
                compose.onNode(hasSetTextAction()).assertIsFocused().assertTextContains("cat score:5..25")
                compose.runOnIdle { assertFalse(queries.any { "5..25" in it }) }
                compose.onNodeWithContentDescription("Show search filters").performClick()
                compose.onNodeWithText("Search posts").performClick()
                try { compose.waitUntil(10_000) { queries.contains("cat score:5..25") } } catch (error: Throwable) { throw AssertionError("submittedQuery=${observedModel.query.value}; observedQueries=$queries", error) }
                compose.onNodeWithContentDescription("Show search filters").assertExists()
            } finally {
                compose.runOnUiThread { context.viewModelStore.clear(); mutations.close(); sessions.invalidate() }
                database.close()
                context.deleteDatabase("$name.db")
                scope.cancel(); scope.coroutineContext.job.join(); file.delete()
            }
        }
    }

    @Test fun aPickedMetatagNameWaitsForItsValueAndAPickedValueEndsTheTerm(): Unit = runBlocking {
        val context = compose.activity
        val name = "metatag-${UUID.randomUUID()}"
        val database = AppDatabase.open(context, "$name.db")
        val file = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
        val sessions = ApiSessionProvider()
        val postRepository = PostsRepository()
        val mutations = PostMutations(sessions, postRepository)
        LoopbackServer { request ->
            ProbeResponse(if (android.net.Uri.parse(request.path).path == "/posts.json") "{\"posts\":[]}".toByteArray() else "[]".toByteArray())
        }.use { server ->
            try {
                database.identities().create(IdentityRecord(name, server.baseUrl, encryptedSecrets = byteArrayOf(1)), AccountPreferences(name))
                val repository = IdentityRepository(database.identities(), SecretVault(), globals)
                compose.runOnUiThread {
                    sessions.replace(IdentitySummary(name, server.baseUrl, "", 0), IdentitySecrets())
                    val exporter = cc.neonteam.e1547.core.files.MediaExporter(context)
                    context.viewModelStore.put("$name:search:", PostsViewModel(sessions, repository, postRepository, globals, SavedStateHandle(),
                        cc.neonteam.e1547.feature.follows.FollowRepository(database), cc.neonteam.e1547.feature.history.HistoryRepository(database), mutations,
                        cc.neonteam.e1547.feature.tasks.TaskRepository(database, globals, exporter, cc.neonteam.e1547.feature.tasks.TaskRunner(database, repository, globals,
                            cc.neonteam.e1547.core.files.DownloadService(context), exporter, PostWriteLocks(), sessions, postRepository), cc.neonteam.e1547.feature.tasks.TaskScheduler(context))))
                    context.setContent { E1547Theme { Box(Modifier.fillMaxSize().safeDrawingPadding()) {
                        PostsScreen(name, "search", "", onOpenPost = {}, onChallenge = {})
                    } } }
                }
                val field = compose.onNode(hasSetTextAction())
                field.assertIsFocused().performTextReplacement("tag_1 ord")
                compose.waitUntil(10_000) { compose.onAllNodesWithText("order:").fetchSemanticsNodes().isNotEmpty() }
                compose.onNodeWithText("order:").performClick()
                field.assert(hasText("tag_1 order:"))
                compose.waitUntil(10_000) { compose.onAllNodesWithText("order:artist_tags").fetchSemanticsNodes().isNotEmpty() }
                field.performTextReplacement("tag_1 -order:sc")
                compose.waitUntil(10_000) { compose.onAllNodesWithText("-order:score_asc").fetchSemanticsNodes().isNotEmpty() }
                compose.onNodeWithText("-order:score_asc").performClick()
                field.assert(hasText("tag_1 -order:score_asc "))
            } finally {
                compose.runOnUiThread { context.setContent {}; context.viewModelStore.clear(); mutations.close(); sessions.invalidate() }
                database.close()
                context.deleteDatabase("$name.db")
                scope.cancel(); scope.coroutineContext.job.join(); file.delete()
            }
        }
    }
}
