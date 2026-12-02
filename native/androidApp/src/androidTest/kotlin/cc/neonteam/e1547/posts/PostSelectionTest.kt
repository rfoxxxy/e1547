package cc.neonteam.e1547.posts

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.lifecycle.SavedStateHandle
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.files.*
import cc.neonteam.e1547.core.identity.*
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.follows.FollowRepository
import cc.neonteam.e1547.feature.history.HistoryRepository
import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.feature.tasks.*
import cc.neonteam.e1547.probe.*
import cc.neonteam.e1547.theme.E1547Theme
import java.io.File
import java.util.UUID
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class PostSelectionTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()
    @Test fun selectAllTogglesActualVisibleIdsWithoutSelectingDeniedOrDuplicatePosts(): Unit = runBlocking {
        val context = compose.activity
        val name = "selection-${UUID.randomUUID()}"
        val db = AppDatabase.open(context, "$name.db")
        val preferenceFile = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { preferenceFile }))
        val sessions = ApiSessionProvider()
        val posts = PostsRepository()
        val mutations = PostMutations(sessions, posts)
        lateinit var model: PostsViewModel
        LoopbackServer { request ->
            val page = android.net.Uri.parse(request.path).getQueryParameter("page")?.toIntOrNull() ?: 1
            val ids = if (page == 1) listOf(1L, 1L, 2L, 3L) else emptyList()
            ProbeResponse("{\"posts\":[${ids.joinToString(",") { id -> """{"id":$id,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":null,"width":640,"height":480},"preview":{"jpg":null}},"tags":{"general":["${if (id == 3L) "blocked" else "cat"}"]},"rating":"s","stats":{"score":{"total":20},"fav_count":0},"uploader_id":1,"pools":[],"flags":{"deleted":false}}""" }}]}".toByteArray())
        }.use { server ->
            try {
                db.identities().create(IdentityRecord(name, server.baseUrl, encryptedSecrets = byteArrayOf(1)), AccountPreferences(name, blacklist = "blocked", writeHistory = false))
                val identities = IdentityRepository(db.identities(), SecretVault(), globals)
                compose.runOnUiThread {
                    sessions.replace(IdentitySummary(name, server.baseUrl, "", 0), IdentitySecrets())
                    model = PostsViewModel(sessions, identities, posts, globals, SavedStateHandle(), FollowRepository(db), HistoryRepository(db), mutations,
                        TaskRepository(db, globals, MediaExporter(context), TaskRunner(db, identities, globals, DownloadService(context), MediaExporter(context), PostWriteLocks(), sessions, posts), TaskScheduler(context)))
                    context.viewModelStore.put("$name:home:", model)
                    context.setContent { E1547Theme { Box(Modifier.fillMaxSize().safeDrawingPadding()) {
                        PostsScreen(name, "home", onOpenPost = {}, onChallenge = {})
                    } } }
                }
                compose.waitUntil(10_000) { model.visibleLoaded.value.map { it.id }.toSet() == setOf(1L, 2L) }
                compose.runOnIdle { model.toggleSelection(1); assertEquals(listOf(1L), model.selection.value) }
                compose.onNodeWithText("Select all loaded").performClick()
                compose.runOnIdle { assertEquals(setOf(1L, 2L), model.selection.value.toSet()); assertFalse(3L in model.selection.value) }
                compose.onNodeWithText("Deselect all").performClick()
                compose.runOnIdle { assertTrue(model.selection.value.isEmpty()) }
                compose.onNodeWithText("Deselect all").assertDoesNotExist()
                compose.runOnIdle { model.toggleSelection(2) }
                compose.onNodeWithText("Select all loaded").assertExists()
            } finally {
                compose.runOnUiThread { context.viewModelStore.clear(); mutations.close(); sessions.invalidate() }
                scope.cancel(); scope.coroutineContext.job.join(); db.close(); context.deleteDatabase("$name.db"); preferenceFile.delete()
            }
        }
    }
}
