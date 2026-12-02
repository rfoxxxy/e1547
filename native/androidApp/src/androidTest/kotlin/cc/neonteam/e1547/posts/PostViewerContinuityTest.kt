package cc.neonteam.e1547.posts

import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.mutableStateOf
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
import java.util.concurrent.CountDownLatch
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class PostViewerContinuityTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun allowedRuleSurvivesDetailFullscreenNeighborAndBack() = withFixture(blacklist = "blocked\nsecret") {
        compose.runOnIdle { source.allowRule("blocked") }
        compose.waitUntil(10_000) { source.visibleLoaded.value.map { it.id } == listOf(41L, 42L) }
        enter(41)
        compose.onNodeWithContentDescription("Open post 41").assertIsDisplayed()
        compose.onNodeWithText("Hidden by your blacklist").assertDoesNotExist()
        compose.onNodeWithText("Fullscreen").performClick()
        compose.waitUntil(5_000) { fullscreen.value }
        compose.onNodeWithContentDescription("Open post 41").performTouchInput { swipeLeft() }
        compose.waitUntil(5_000) { detail.state.value.selectedId == 42L }
        compose.onNodeWithContentDescription("Open post 42").assertIsDisplayed()
        compose.onNodeWithText("Hidden by your blacklist").assertDoesNotExist()
        compose.onNodeWithText("Exit fullscreen").performClick()
        back()
        assertEquals(setOf("blocked"), source.visibility.value.allowedRules)
        compose.onNodeWithContentDescription("Open post 41").assertIsDisplayed()
        compose.onNodeWithContentDescription("Open post 43").assertDoesNotExist()
    }

    @Test fun cachedSelectionsRecordHistoryWhileRefreshIsHeldAndThenFails() = withFixture(holdRefresh = true) {
        enter(41)
        compose.waitUntil(5_000) { refreshStarted.get() }
        compose.onNodeWithText("Cached post 41").performScrollTo().assertIsDisplayed()
        awaitVisits(setOf(41L))
        compose.onNode(hasTestTag("post_detail_page") and hasAnyDescendant(hasText("Cached post 41"))).performTouchInput { swipeLeft() }
        compose.waitUntil(5_000) { detail.state.value.selectedId == 42L }
        compose.onNodeWithText("Cached post 42").performScrollTo().assertIsDisplayed()
        val visits = awaitVisits(setOf(41L, 42L))
        assertEquals(setOf("Cached post 41", "Cached post 42"), visits.map { it.subtitle }.toSet())
        assertFalse("The unselected cached neighbor must not become a visit", visits.any { it.link.endsWith("/43") })
        assertTrue("History must not wait for the blocked metadata response", detail.state.value.loading)
        releaseRefresh.countDown()
        compose.waitUntil(10_000) { !detail.state.value.loading && detail.state.value.error != null }
        assertEquals(visits, itemVisits())
    }

    @Test fun onePostExceptionDoesNotTransferToAnUnrelatedStandalonePost() = withFixture(blacklist = "blocked\nsecret") {
        compose.runOnIdle { source.allowPost(41) }
        compose.waitUntil(5_000) { source.visibleLoaded.value.map { it.id } == listOf(41L) }
        enter(41)
        compose.onNodeWithContentDescription("Open post 41").assertIsDisplayed()
        back()
        standalone(41)
        compose.waitUntil(10_000) { !detail.state.value.loading && detail.rules.value != null }
        compose.onNodeWithText("Hidden by your blacklist").assertIsDisplayed()
        compose.onNodeWithContentDescription("Open post 41").assertDoesNotExist()
    }

    @Test fun disabledFilteringKeepsExplicitlyAdmittedPostsVisible() = withFixture(blacklist = "blocked\nsecret") {
        compose.runOnIdle { source.setFiltering(false) }
        compose.waitUntil(5_000) { source.visibleLoaded.value.size == 3 }
        enter(43)
        compose.onNodeWithContentDescription("Open post 43").assertIsDisplayed()
        compose.onNodeWithText("Hidden by your blacklist").assertDoesNotExist()
        back()
        assertFalse(source.visibility.value.enabled)
    }

    @Test fun confirmedFavoritesStayVisibleWithoutLoadingUnknownOrDeniedNeighbors() = withFixture(blacklist = "blocked\nsecret", favorites = true) {
        compose.waitUntil(5_000) { source.visibleLoaded.value.map { it.id } == listOf(41L) }
        enter(41)
        compose.onNodeWithContentDescription("Open post 41").assertIsDisplayed()
        compose.onNodeWithText("Hidden by your blacklist").assertDoesNotExist()
        assertFalse(requests.any { it.startsWith("/image-42") || it.startsWith("/image-43") })
    }

    @Test fun standaloneFavoriteBypassRequiresConfirmedFavoriteState() = withFixture(blacklist = "blocked\nsecret") {
        standalone(42)
        compose.waitUntil(10_000) { !detail.state.value.loading && detail.state.value.posts.isNotEmpty() && detail.rules.value != null }
        compose.runOnIdle {
            repository.change(requireNotNull(sessions.session.value), detail.state.value.posts.single()) {
                it.copy(favorited = true, favoriteStateKnown = false)
            }
        }
        compose.onNodeWithText("Hidden by your blacklist").assertIsDisplayed()
        assertFalse(requests.any { it.startsWith("/image-42") })
        compose.runOnIdle {
            repository.change(requireNotNull(sessions.session.value), detail.state.value.posts.single()) {
                it.copy(favorited = true, favoriteStateKnown = true)
            }
        }
        compose.onNodeWithContentDescription("Open post 42").assertIsDisplayed()
    }

    @Test fun openingCachedMiddlePostDoesNotVisitItsUnseenNeighbors() = withFixture(holdRefresh = true) {
        enter(42)
        compose.onNodeWithContentDescription("Open post 42").assertIsDisplayed()
        val visits = awaitVisits(setOf(42L))
        assertEquals("Cached post 42", visits.single().subtitle)
    }

    @Test fun displayedCachedPostsStillRespectHistoryRecordingOff() = withFixture(holdRefresh = true, writeHistory = false) {
        enter(41)
        compose.waitUntil(5_000) { refreshStarted.get() }
        compose.onNode(hasTestTag("post_detail_page") and hasAnyDescendant(hasText("Cached post 41"))).performTouchInput { swipeLeft() }
        compose.waitUntil(5_000) { detail.state.value.selectedId == 42L }
        releaseRefresh.countDown()
        compose.waitUntil(10_000) { !detail.state.value.loading && detail.state.value.error != null }
        assertTrue(itemVisits().isEmpty())
    }

    @Test fun releasedSourcesAndReplacedSessionsRejectAdmissionAndVisitCallbacks() = withFixture(blacklist = "blocked\nsecret") {
        compose.runOnIdle { source.allowRule("blocked") }
        compose.waitUntil(5_000) { source.visibleLoaded.value.size == 2 }
        enter(41)
        compose.onNodeWithText("Cached post 41").performScrollTo().assertIsDisplayed()
        awaitVisits(setOf(41L))
        compose.waitUntil(5_000) { !detail.state.value.loading }
        compose.runOnIdle {
            val session = requireNotNull(sessions.session.value)
            val shown = detail.state.value.posts.first { it.id == 41L }
            repository.release(requireNotNull(repository.viewer.value).sourceId)
            detail.allow(shown.id)
            assertTrue(detail.state.value.allowedPosts.isEmpty())
            assertFalse(detail.canDisplay(shown, listOf("blocked")))
            assertFalse(detail.canDisplay(shown.copy(favorited = true, favoriteStateKnown = true), listOf("blocked")))
            assertFalse(detail.recordVisit(session, shown))
            val replacement = sessions.replace(session.identity, IdentitySecrets())
            detail.allow(shown.id)
            assertTrue(detail.state.value.allowedPosts.isEmpty())
            assertFalse(detail.canDisplay(shown, listOf("blocked")))
            assertFalse(detail.recordVisit(session, shown))
            assertFalse(detail.recordVisit(replacement, shown))
        }
    }

    private fun withFixture(blacklist: String = "", holdRefresh: Boolean = false, favorites: Boolean = false,
        writeHistory: Boolean = true, block: suspend Fixture.() -> Unit): Unit = runBlocking {
        val fixture = Fixture(blacklist, holdRefresh, favorites, writeHistory)
        try { fixture.start(); fixture.block() } finally { fixture.close() }
    }

    private inner class Fixture(private val blacklist: String, private val holdRefresh: Boolean,
        private val favorites: Boolean, private val writeHistory: Boolean) {
        private val activity = compose.activity
        private val name = "viewer-${UUID.randomUUID()}"
        private val database = AppDatabase.open(activity, "$name.db")
        private val preferenceFile = File(activity.cacheDir, "$name.preferences_pb")
        private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        private val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { preferenceFile }))
        val sessions = ApiSessionProvider()
        val repository = PostsRepository()
        private val mutations = PostMutations(sessions, repository)
        val fullscreen = mutableStateOf(false)
        private val selectedRoute = mutableStateOf<Long?>(null)
        val refreshStarted = AtomicBoolean(false)
        val releaseRefresh = CountDownLatch(1)
        val requests = CopyOnWriteArrayList<String>()
        private val bytes = activity.assets.open("media/sample.jpg").use { it.readBytes() }
        lateinit var source: PostsViewModel
        lateinit var detail: PostDetailViewModel
        private lateinit var identities: IdentityRepository
        private lateinit var history: HistoryRepository
        private lateinit var tasks: TaskRepository
        private lateinit var shares: FileShareService
        private val server = LoopbackServer { request ->
            requests += request.path
            val uri = android.net.Uri.parse(request.path)
            when {
                uri.path?.startsWith("/image-") == true -> ProbeResponse(bytes, "image/jpeg")
                uri.path in listOf("/posts.json", "/favorites.json") -> {
                    val records = if (uri.getQueryParameter("page") == "1") (41L..43L).joinToString(",") { postJson(it, request.headers.getValue("host"), favorites) } else ""
                    ProbeResponse("{\"posts\":[$records]}".toByteArray())
                }
                uri.path?.startsWith("/posts/") == true -> {
                    val id = requireNotNull(uri.path).substringAfterLast('/').substringBefore('.').toLong()
                    if (holdRefresh) {
                        if (id == 41L) { refreshStarted.set(true); releaseRefresh.await(30, TimeUnit.SECONDS) }
                        ProbeResponse("{}".toByteArray(), status = "503 Unavailable")
                    } else ProbeResponse("{\"post\":${postJson(id, request.headers.getValue("host"), favorites)}}".toByteArray())
                }
                else -> ProbeResponse("[]".toByteArray())
            }
        }

        suspend fun start() {
            val mode = if (favorites) "favorites" else "home"
            val username = if (favorites) "reader" else ""
            database.identities().create(IdentityRecord(name, server.baseUrl, username = username, encryptedSecrets = byteArrayOf(1)),
                AccountPreferences(name, blacklist = blacklist, trimHistory = false, writeHistory = writeHistory))
            identities = IdentityRepository(database.identities(), SecretVault(), globals)
            history = HistoryRepository(database)
            val downloads = DownloadService(activity)
            val exporter = MediaExporter(activity)
            tasks = TaskRepository(database, globals, exporter,
                TaskRunner(database, identities, globals, downloads, exporter, PostWriteLocks(), sessions, repository), TaskScheduler(activity))
            shares = FileShareService(activity, downloads, ShareCache(activity))
            compose.runOnUiThread {
                sessions.replace(IdentitySummary(name, server.baseUrl, username, 0), IdentitySecrets(apiKey = if (favorites) "test-key" else null))
                source = PostsViewModel(sessions, identities, repository, globals, SavedStateHandle(), FollowRepository(database), history, mutations, tasks)
                activity.viewModelStore.put("$name:$mode:", source)
                activity.setContent { E1547Theme { Box(Modifier.fillMaxSize().safeDrawingPadding()) {
                    val postId = selectedRoute.value
                    if (postId == null) PostsScreen(name, mode, onOpenPost = ::openDetail, onChallenge = {})
                    else {
                        BackHandler { selectedRoute.value = null }
                        PostDetailScreen(name, postId, fullscreen.value, { fullscreen.value = it }, {}, {}, {}, {},
                            onClose = { selectedRoute.value = null }, onSignIn = {}, onEdit = {})
                    }
                } } }
            }
            compose.waitUntil(10_000) { source.loaded.value.size == 3 }
        }

        private fun openDetail(id: Long) {
            detail = PostDetailViewModel(sessions, identities, repository, mutations, globals, SavedStateHandle(), history, tasks, shares, FollowRepository(database))
            activity.viewModelStore.put("$name:post:$id", detail)
            selectedRoute.value = id
        }

        fun enter(id: Long) {
            compose.onNodeWithContentDescription("Open post $id").performClick()
            compose.waitUntil(10_000) { selectedRoute.value == id && detail.state.value.posts.any { it.id == id } && detail.rules.value != null }
        }

        fun back() {
            compose.runOnIdle { activity.onBackPressedDispatcher.onBackPressed() }
            compose.waitUntil(5_000) { selectedRoute.value == null }
        }

        fun standalone(id: Long) {
            compose.runOnIdle { openDetail(id) }
        }

        suspend fun itemVisits() = database.history().all(name).filter { it.category == "ITEMS" && it.type == "POSTS" }

        suspend fun awaitVisits(ids: Set<Long>): List<HistoryRecord> {
            val visits = withTimeoutOrNull(5_000) { database.history().observe(name).first { rows ->
                rows.filter { it.category == "ITEMS" && it.type == "POSTS" }.map { it.link.substringAfterLast('/').toLong() }.toSet() == ids
            } }?.filter { it.category == "ITEMS" && it.type == "POSTS" }
            assertNotNull("Actually displayed cached posts must be recorded before metadata refresh completes: $ids", visits)
            return requireNotNull(visits)
        }

        suspend fun close() {
            releaseRefresh.countDown()
            compose.runOnUiThread { activity.setContent {}; activity.viewModelStore.clear(); mutations.close(); sessions.invalidate() }
            server.close()
            scope.cancel(); scope.coroutineContext.job.join()
            database.close(); activity.deleteDatabase("$name.db"); preferenceFile.delete()
        }
    }
}

private fun postJson(id: Long, host: String, favorites: Boolean) = """{"id":$id,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":"http://$host/image-$id.jpg","width":640,"height":480},"preview":{"jpg":"http://$host/image-$id.jpg"}},"tags":{"general":["${if (id == 43L) "secret" else "blocked"}"]},"description":"Cached post $id","rating":"s","stats":{${if (favorites && id == 42L) "" else "\"is_favorited\":${favorites && id == 41L},"}"score":{"total":20},"fav_count":0},"uploader_id":1,"pools":[],"flags":{"deleted":false}}"""
