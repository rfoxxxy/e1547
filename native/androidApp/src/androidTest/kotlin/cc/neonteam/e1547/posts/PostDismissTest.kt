package cc.neonteam.e1547.posts

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.unit.dp
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.lifecycle.SavedStateHandle
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.ui.NavDisplay
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.files.*
import cc.neonteam.e1547.core.identity.*
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.follows.*
import cc.neonteam.e1547.feature.history.HistoryRepository
import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.feature.tasks.*
import cc.neonteam.e1547.probe.*
import cc.neonteam.e1547.theme.E1547Theme
import cc.neonteam.e1547.ui.navigation.DragCloseSignal
import cc.neonteam.e1547.ui.navigation.PostTransitionHost
import cc.neonteam.e1547.ui.navigation.postDismissMetadata
import androidx.compose.runtime.remember
import androidx.compose.ui.geometry.Offset
import androidx.navigationevent.DirectNavigationEventInput
import androidx.navigationevent.NavigationEvent
import java.io.File
import java.util.UUID
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

/** Drag-to-close inside a real navigation host: it closes from the top, scrolls otherwise, and leaves paging alone. */
class PostDismissTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun draggingDownAtTheTopClosesWhileScrolledContentAndPagingKeepTheirGestures() = runBlocking {
        val context = compose.activity
        val name = "post-dismiss-${UUID.randomUUID()}"
        val database = AppDatabase.open(context, "$name.db")
        val file = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
        val sessions = ApiSessionProvider()
        val posts = PostsRepository()
        val mutations = PostMutations(sessions, posts)
        val stack = mutableStateListOf("grid")
        val bytes = context.assets.open("media/sample.jpg").use { it.readBytes() }
        lateinit var detail: PostDetailViewModel
        LoopbackServer { request ->
            val uri = android.net.Uri.parse(request.path)
            val image = "http://${request.headers["host"]}/image.jpg"
            when (uri.path) {
                "/image.jpg" -> ProbeResponse(bytes, "image/jpeg")
                "/posts/41.json", "/posts/42.json" -> ProbeResponse("{\"post\":${postJson(uri.path.orEmpty().filter(Char::isDigit).toLong(), image)}}".toByteArray())
                "/posts.json" -> ProbeResponse((if (uri.getQueryParameter("page") == "1") "{\"posts\":[${postJson(41, image)},${postJson(42, image)}]}"
                    else "{\"posts\":[]}").toByteArray())
                else -> ProbeResponse("[]".toByteArray())
            }
        }.use { server ->
            try {
                database.identities().create(IdentityRecord(name, server.baseUrl, encryptedSecrets = byteArrayOf(1)), AccountPreferences(name, homeTags = "cat"))
                val identities = IdentityRepository(database.identities(), SecretVault(), globals)
                val history = HistoryRepository(database)
                val downloads = DownloadService(context)
                val exporter = MediaExporter(context)
                val tasks = TaskRepository(database, globals, exporter,
                    TaskRunner(database, identities, globals, downloads, exporter, PostWriteLocks(), sessions, posts), TaskScheduler(context))
                val shares = FileShareService(context, downloads, ShareCache(context))
                compose.runOnUiThread {
                    sessions.replace(IdentitySummary(name, server.baseUrl, "", 0), IdentitySecrets())
                    context.viewModelStore.put("$name:home:", PostsViewModel(sessions, identities, posts, globals, SavedStateHandle(),
                        FollowRepository(database), history, mutations, tasks))
                    context.setContent { E1547Theme { Box(Modifier.fillMaxSize().safeDrawingPadding()) {
                        val signal = remember { DragCloseSignal() }
                        PostTransitionHost(signal = signal) { shared ->
                            val dismiss = postDismissMetadata(androidx.compose.ui.platform.LocalDensity.current, signal)
                            NavDisplay(stack, onBack = { stack.removeAt(stack.lastIndex) }, sharedTransitionScope = shared, entryProvider = { key ->
                                if (key == "grid") NavEntry(key) {
                                    PostsScreen(name, "home", onOpenPost = {
                                        detail = PostDetailViewModel(sessions, identities, posts, mutations, globals,
                                            SavedStateHandle(), history, tasks, shares, FollowRepository(database))
                                        context.viewModelStore.put("$name:post:$it", detail)
                                        stack.add("post:$it")
                                    }, onChallenge = {})
                                } else NavEntry(key, metadata = dismiss) {
                                    PostDetailScreen(name, key.substringAfter(':').toLong(), false, {}, {}, {}, {}, {},
                                        onClose = { stack.remove(key) }, onSignIn = {}, onEdit = {})
                                }
                            })
                        }
                    } } }
                }
                fun open() {
                    compose.waitUntil(10_000) { compose.onAllNodesWithContentDescription("Open post 41").fetchSemanticsNodes().isNotEmpty() }
                    compose.onNodeWithContentDescription("Open post 41").performClick()
                    compose.waitUntil(10_000) { stack.size == 2 && detail.state.value.posts.size == 2 && !detail.state.value.loading }
                    compose.waitUntil(10_000) { compose.onAllNodesWithTag("post_detail_media").fetchSemanticsNodes().isNotEmpty() }
                    compose.waitForIdle()
                }
                open()
                val page = compose.onNodeWithTag("post_detail_page")
                val media = compose.onNodeWithTag("post_detail_media")

                // A horizontal swipe still pages to the neighbour.
                page.performTouchInput { swipeLeft() }
                compose.waitUntil(10_000) { detail.state.value.selectedId == 42L }
                compose.waitForIdle()
                assertEquals(2, stack.size)
                page.performTouchInput { swipeRight() }
                compose.waitUntil(10_000) { detail.state.value.selectedId == 41L }
                compose.waitForIdle()

                // A page scrolled down scrolls back instead of closing, even when the drag carries on past its top.
                val top = media.getUnclippedBoundsInRoot().top
                page.performTouchInput { swipeUp(startY = height * 0.8f, endY = height * 0.4f, durationMillis = 800) }
                compose.waitForIdle()
                assertTrue("The page must have scrolled down", media.getUnclippedBoundsInRoot().top < top - 40.dp)
                page.performTouchInput { swipeDown(startY = height * 0.3f, endY = height * 0.9f, durationMillis = 600) }
                compose.waitForIdle()
                assertEquals("A drag that began below the top only scrolls", 2, stack.size)
                assertEquals(top.value, media.getUnclippedBoundsInRoot().top.value, 2f)

                // A system back without an edge (a long-pressed 3-button Back on API 36+) keeps the default predictive pop,
                // which shrinks the page in place instead of moving it down like the drag.
                val resting = page.getUnclippedBoundsInRoot()
                val system = DirectNavigationEventInput()
                compose.runOnUiThread {
                    context.navigationEventDispatcher.addInput(system)
                    system.backStarted(NavigationEvent(swipeEdge = NavigationEvent.EDGE_NONE, progress = 0f))
                    system.backProgressed(NavigationEvent(swipeEdge = NavigationEvent.EDGE_NONE, progress = 0.5f))
                }
                compose.waitForIdle()
                val systemBack = page.getUnclippedBoundsInRoot()
                compose.runOnUiThread { system.backCancelled(); context.navigationEventDispatcher.removeInput(system) }
                compose.waitForIdle()
                assertTrue("A system back must preview the pop: $resting -> $systemBack", systemBack.left > resting.left + 8.dp)
                assertTrue("A system back must not slide the page down: $resting -> $systemBack", slide(resting, systemBack) < 40.dp)
                assertEquals(2, stack.size)

                // At the top, the page follows a held drag down, and releasing it closes the post back to the grid.
                page.performTouchInput { down(Offset(centerX, height * 0.3f)); repeat(10) { moveBy(Offset(0f, height * 0.04f)) } }
                compose.waitForIdle()
                val dragged = page.getUnclippedBoundsInRoot()
                assertTrue("The dragged page moves down with the finger: $resting -> $dragged", slide(resting, dragged) > 100.dp)
                page.performTouchInput { up() }
                compose.waitUntil(10_000) { stack.size == 1 }
                compose.waitUntil(10_000) { compose.onAllNodesWithTag("post_detail_page").fetchSemanticsNodes().isEmpty() }
                compose.onNodeWithContentDescription("Open post 41").assertIsDisplayed()

                // With the setting off, the same drag leaves the post open.
                globals.swipeToClose(false)
                open()
                compose.onNodeWithTag("post_detail_page").performTouchInput { swipeDown(startY = height * 0.3f, endY = height * 0.9f, durationMillis = 300) }
                compose.waitForIdle()
                assertEquals(2, stack.size)
            } finally {
                compose.runOnUiThread { context.setContent {}; context.viewModelStore.clear(); mutations.close(); sessions.invalidate() }
                database.close()
                context.deleteDatabase("$name.db")
                scope.cancel(); scope.coroutineContext.job.join(); file.delete()
            }
        }
    }
}

/**
 * How far [to] moved down beyond what a shrink about the centre explains. Semantics bounds keep the unscaled
 * size, but their corner follows the layer, so a pure shrink moves the top about as much as the left.
 */
private fun slide(from: androidx.compose.ui.unit.DpRect, to: androidx.compose.ui.unit.DpRect) = (to.top - from.top) - (to.left - from.left)

private fun postJson(id: Long, image: String) = """{"id":$id,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":"$image","width":640,"height":480},"preview":{"jpg":"$image"}},"tags":{"general":[${(1..60).joinToString(",") { "\"tag_${id}_$it\"" }}]},"description":"","rating":"s","stats":{"score":{"total":20},"fav_count":0},"uploader_id":1,"pools":[],"flags":{"deleted":false}}"""
