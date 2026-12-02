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
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class RefreshNoteFlowTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun aPulledRefreshSaysWhenResultsAreUnchangedOrTheRefreshFailed() = runBlocking {
        val context = compose.activity
        val name = "refresh-note-${UUID.randomUUID()}"
        val database = AppDatabase.open(context, "$name.db")
        val file = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
        val sessions = ApiSessionProvider()
        val repository = PostsRepository()
        val mutations = PostMutations(sessions, repository)
        val ids = AtomicReference(listOf(41L))
        val failing = AtomicReference(false)
        val firstPages = AtomicInteger()
        val bytes = context.assets.open("media/sample.jpg").use { it.readBytes() }
        lateinit var model: PostsViewModel
        LoopbackServer { request ->
            val uri = android.net.Uri.parse(request.path)
            val image = "http://${request.headers["host"]}/image.jpg"
            when (uri.path) {
                "/image.jpg" -> ProbeResponse(bytes, "image/jpeg")
                "/posts.json" -> when {
                    uri.getQueryParameter("page") != "1" -> ProbeResponse("{\"posts\":[]}".toByteArray())
                    failing.get() -> ProbeResponse("{}".toByteArray(), status = "500 Internal Server Error").also { firstPages.incrementAndGet() }
                    else -> ProbeResponse("{\"posts\":[${ids.get().joinToString(",") { postJson(it, image) }}]}".toByteArray()).also { firstPages.incrementAndGet() }
                }
                else -> ProbeResponse("[]".toByteArray())
            }
        }.use { server ->
            try {
                database.identities().create(IdentityRecord(name, server.baseUrl, encryptedSecrets = byteArrayOf(1)), AccountPreferences(name))
                val identities = IdentityRepository(database.identities(), SecretVault(), globals)
                val exporter = MediaExporter(context)
                val tasks = TaskRepository(database, globals, exporter, TaskRunner(database, identities, globals,
                    DownloadService(context), exporter, PostWriteLocks(), sessions, repository), TaskScheduler(context))
                compose.runOnUiThread {
                    sessions.replace(IdentitySummary(name, server.baseUrl, "", 0), IdentitySecrets())
                    model = PostsViewModel(sessions, identities, repository, globals, SavedStateHandle(), FollowRepository(database),
                        HistoryRepository(database), mutations, tasks)
                    context.viewModelStore.put("$name:search:cat", model)
                    context.setContent { E1547Theme { Box(Modifier.fillMaxSize().safeDrawingPadding()) {
                        PostsScreen(name, "search", "cat", onOpenPost = {}, onChallenge = {})
                    } } }
                }
                compose.waitUntil(10_000) { model.visibleLoaded.value.map { it.id } == listOf(41L) }

                fun pull(): Int {
                    val before = firstPages.get()
                    compose.onNodeWithContentDescription("Open post 41").performTouchInput { swipeDown(startY = top, endY = bottom + 600f) }
                    compose.waitUntil(10_000) { firstPages.get() > before }
                    return before
                }

                pull()
                compose.waitUntil(10_000) { compose.onAllNodesWithText("Up to date").fetchSemanticsNodes().isNotEmpty() }
                compose.onNodeWithText("Failed to refresh").assertDoesNotExist()

                ids.set(listOf(42L, 41L))
                pull()
                compose.waitUntil(10_000) { model.firstPage == listOf(42L, 41L) && model.visibleLoaded.value.size == 2 }
                compose.waitForIdle()
                compose.onNodeWithText("Up to date").assertDoesNotExist()
                compose.onNodeWithText("Failed to refresh").assertDoesNotExist()

                failing.set(true)
                pull()
                compose.waitUntil(15_000) { compose.onAllNodesWithText("Failed to refresh").fetchSemanticsNodes().isNotEmpty() }
                compose.onNodeWithText("Up to date").assertDoesNotExist()
                compose.waitUntil(10_000) { compose.onAllNodesWithText("Failed to refresh").fetchSemanticsNodes().isEmpty() }
            } finally {
                compose.runOnUiThread { context.setContent {}; context.viewModelStore.clear(); mutations.close(); sessions.invalidate() }
                database.close()
                context.deleteDatabase("$name.db")
                scope.cancel(); scope.coroutineContext.job.join(); file.delete()
            }
        }
    }
}

private fun postJson(id: Long, image: String) = """{"id":$id,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":"$image","width":640,"height":480},"preview":{"jpg":"$image"}},"tags":{"general":["cat"]},"description":"","rating":"s","stats":{"score":{"total":1},"fav_count":0},"uploader_id":1,"pools":[],"flags":{"deleted":false}}"""
