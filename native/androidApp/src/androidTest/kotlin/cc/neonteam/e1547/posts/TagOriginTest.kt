package cc.neonteam.e1547.posts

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
import cc.neonteam.e1547.feature.community.*
import cc.neonteam.e1547.feature.follows.*
import cc.neonteam.e1547.feature.history.HistoryRepository
import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.feature.tasks.*
import cc.neonteam.e1547.probe.*
import cc.neonteam.e1547.theme.E1547Theme
import java.io.File
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class TagOriginTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun sameIdentitySessionReplacementCannotClaimTheOldViewer() {
        val sessions = ApiSessionProvider()
        try {
            val session = sessions.replace(IdentitySummary("fixture", "http://127.0.0.1", "", 0), IdentitySecrets())
            val posts = PostsRepository()
            posts.openViewer("home", session, "cat", listOf(e1547.api.ApiPost(41, null, null, emptyList())), 41, CatalogLoad()) {}
            val replacement = sessions.replace(session.identity, IdentitySecrets())
            assertNull("Replacing credentials keeps the identity but must detach its old search", posts.claimViewer(replacement, 41, null))
        } finally { sessions.invalidate() }
    }

    @Test fun postTagActionsEditAndPersistTheOriginatingHomeExpression() = checkOrigin("home")

    @Test fun poolPostTagsKeepGenericInformationWithoutEditingThePool() = checkOrigin("pool")

    @Test fun standalonePostTagsKeepGenericInformationWithoutAnOrigin() = checkOrigin("standalone")

    @Test fun queryEditsRejectForeignSourcesChangedExpressionsAndReleasedOwners() {
        val sessions = ApiSessionProvider()
        try {
            val session = sessions.replace(IdentitySummary("fixture", "http://127.0.0.1", "", 0), IdentitySecrets())
            val repository = PostsRepository()
            val posts = listOf(e1547.api.ApiPost(41, null, null, emptyList()))
            val edits = mutableListOf<String>()
            fun open(source: String = "home", query: String = "cat rating:s") {
                repository.openViewer(source, session, query, posts, 41, CatalogLoad(), onChangeQuery = edits::add) {}
            }
            open()
            val origin = requireNotNull(repository.claimViewer(session, 41, null))
            assertTrue(repository.changeViewerQuery(origin, session, "cat rating:s dog"))
            assertEquals(listOf("cat rating:s dog"), edits)
            open(source = "search")
            assertFalse(repository.changeViewerQuery(origin, session, "dog"))
            open(query = "cat rating:q")
            assertFalse(repository.changeViewerQuery(origin, session, "dog"))
            open()
            repository.release("unrelated")
            assertTrue(repository.changeViewerQuery(origin, session, "cat rating:s -dog"))
            repository.release("home")
            assertFalse(repository.changeViewerQuery(origin, session, "dog"))
            assertEquals(listOf("cat rating:s dog", "cat rating:s -dog"), edits)
            repository.openViewer("home", session, "cat rating:s", posts, 41, CatalogLoad()) {}
            assertFalse(repository.changeViewerQuery(origin, session, "dog"))
        } finally { sessions.invalidate() }
    }

    @Test fun queryEditsRejectReplacedSessionsEvenWhenTheSameSourceReopens() {
        val sessions = ApiSessionProvider()
        try {
            val session = sessions.replace(IdentitySummary("fixture", "http://127.0.0.1", "", 0), IdentitySecrets())
            val repository = PostsRepository()
            val posts = listOf(e1547.api.ApiPost(41, null, null, emptyList()))
            val edits = mutableListOf<String>()
            repository.openViewer("home", session, "cat", posts, 41, CatalogLoad(), onChangeQuery = edits::add) {}
            val origin = requireNotNull(repository.claimViewer(session, 41, null))
            assertFalse(repository.changeViewerQuery(origin, null, "dog"))
            assertFalse(repository.changeViewerQuery(origin, session.copy(identity = session.identity.copy(id = "other")), "dog"))
            assertFalse(repository.changeViewerQuery(origin, session.copy(identity = session.identity.copy(revision = 1)), "dog"))
            val replacement = sessions.replace(session.identity, IdentitySecrets())
            assertFalse(repository.changeViewerQuery(origin, replacement, "dog"))
            repository.updateCatalog("home", replacement, "cat", posts, CatalogLoad())
            assertNull(repository.viewer.value)
            repository.openViewer("home", replacement, "cat", posts, 41, CatalogLoad(), onChangeQuery = edits::add) {}
            assertFalse(repository.changeViewerQuery(origin, replacement, "dog"))
            assertTrue(edits.isEmpty())
        } finally { sessions.invalidate() }
    }

    private fun checkOrigin(mode: String): Unit = runBlocking {
        val context = compose.activity
        val name = "tag-origin-${UUID.randomUUID()}"
        val database = AppDatabase.open(context, "$name.db")
        val file = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
        val sessions = ApiSessionProvider()
        val posts = PostsRepository()
        val mutations = PostMutations(sessions, posts)
        val community = CommunityMutations(sessions, posts)
        val queries = CopyOnWriteArrayList<String>()
        val detailVisible = mutableStateOf(false)
        val standaloneTag = mutableStateOf<String?>(null)
        val initial = if (mode == "pool") "pool:9" else "cat rating:s score:>=20 -dog"
        val routeQuery = if (mode == "pool") "9" else ""
        val bytes = context.assets.open("media/sample.jpg").use { it.readBytes() }
        lateinit var home: PostsViewModel
        lateinit var detail: PostDetailViewModel
        LoopbackServer { request ->
            val uri = android.net.Uri.parse(request.path)
            when (uri.path) {
                "/image.jpg" -> ProbeResponse(bytes, "image/jpeg")
                "/posts.json" -> {
                    queries.add(uri.getQueryParameter("tags").orEmpty())
                    val post = if (uri.getQueryParameter("page") == "1") postJson("http://${request.headers["host"]}/image.jpg") else ""
                    ProbeResponse("{\"posts\":[$post]}".toByteArray())
                }
                "/posts/41.json" -> ProbeResponse("{\"post\":${postJson("http://${request.headers["host"]}/image.jpg")}}".toByteArray())
                "/pools/9.json" -> ProbeResponse("""{"id":9,"name":"fixture","post_ids":[41]}""".toByteArray())
                else -> ProbeResponse("[]".toByteArray())
            }
        }.use { server ->
            try {
                database.identities().create(IdentityRecord(name, server.baseUrl, encryptedSecrets = byteArrayOf(1)),
                    AccountPreferences(name, homeTags = initial, trimHistory = false))
                val identities = IdentityRepository(database.identities(), SecretVault(), globals)
                val history = HistoryRepository(database)
                val downloads = DownloadService(context)
                val exporter = MediaExporter(context)
                val tasks = TaskRepository(database, globals, exporter,
                    TaskRunner(database, identities, globals, downloads, exporter, PostWriteLocks(), sessions, posts), TaskScheduler(context))
                val shares = FileShareService(context, downloads, ShareCache(context))
                compose.runOnUiThread {
                    sessions.replace(IdentitySummary(name, server.baseUrl, "", 0), IdentitySecrets())
                    home = PostsViewModel(sessions, identities, posts, globals, SavedStateHandle(), FollowRepository(database), history, mutations, tasks)
                    context.viewModelStore.put("$name:$mode:$routeQuery", home)
                    context.viewModelStore.put("$name:discovery:TAG:dog", DiscoveryViewModel(sessions, identities,
                        database.savedExpressions(), community, history, FollowSync(database, identities)))
                    if (mode == "standalone") {
                        detail = PostDetailViewModel(sessions, identities, posts, mutations, globals,
                            SavedStateHandle(), history, tasks, shares, FollowRepository(database))
                        context.viewModelStore.put("$name:post:41", detail)
                        detailVisible.value = true
                    }
                    context.setContent { E1547Theme {
                        Box(Modifier.fillMaxSize().safeDrawingPadding()) {
                            val tag = standaloneTag.value
                            when {
                                tag != null -> DiscoveryScreen(name, DiscoveryKind.TAG, tag, {}, {}, {}, {}, {})
                                detailVisible.value -> PostDetailScreen(name, 41, false, {}, {}, {}, {}, {},
                                    onClose = { detailVisible.value = false }, onSignIn = {}, onEdit = {},
                                    onTagInfo = { standaloneTag.value = it })
                                else -> PostsScreen(name, mode, routeQuery, onOpenPost = {
                                    detail = PostDetailViewModel(sessions, identities, posts, mutations, globals,
                                        SavedStateHandle(), history, tasks, shares, FollowRepository(database))
                                    context.viewModelStore.put("$name:post:41", detail)
                                    detailVisible.value = true
                                }, onChallenge = {})
                            }
                        }
                    } }
                }
                if (mode != "standalone") compose.waitUntil(10_000) { home.effectiveQuery.value == initial && home.visibleLoaded.value.isNotEmpty() }
                if (mode != "home") {
                    if (mode == "pool") compose.onNodeWithContentDescription("Open post 41").performClick()
                    compose.waitUntil(10_000) { detailVisible.value && detail.state.value.posts.isNotEmpty() && !detail.state.value.loading }
                    compose.onNodeWithText("dog").performScrollTo().performTouchInput { longClick() }
                    compose.onNodeWithText("Search").assertExists()
                    compose.onNodeWithText("Include").assertDoesNotExist()
                    compose.onNodeWithText("Exclude").assertDoesNotExist()
                    compose.onNodeWithText("Remove").assertDoesNotExist()
                    assertEquals("dog", standaloneTag.value)
                    if (mode == "pool") assertEquals(initial, home.effectiveQuery.value)
                    else assertNull(posts.viewer.value)
                } else listOf(
                    "Include" to "cat rating:s score:>=20 dog",
                    "Exclude" to "cat rating:s score:>=20 -dog",
                    "Remove" to "cat rating:s score:>=20",
                ).forEach { (action, expected) ->
                    compose.onNodeWithContentDescription("Open post 41").performClick()
                    compose.waitUntil(10_000) { detailVisible.value && !detail.state.value.loading }
                    compose.onNodeWithText("dog").performScrollTo().performTouchInput { longClick() }
                    compose.onNodeWithText("Include").assertExists()
                    compose.onNodeWithText("Exclude").assertExists()
                    compose.onNodeWithText("Remove").assertExists()
                    val requestsBeforeEdit = queries.size
                    compose.onNodeWithText(action).performClick()
                    compose.waitUntil(10_000) { !detailVisible.value && home.effectiveQuery.value == expected &&
                        home.visibleLoaded.value.isNotEmpty() && queries.drop(requestsBeforeEdit).contains(expected) }
                    assertEquals(expected, identities.currentPreferences(name)?.homeTags)
                    assertTrue("The original Home pager must reload the edited expression", queries.contains(expected))
                    assertNull("Tag actions must stay attached to the post's owner", standaloneTag.value)
                    assertTrue("The old gallery must close through source invalidation", detail.state.value.closed)
                }
            } finally {
                compose.runOnUiThread { context.setContent {}; context.viewModelStore.clear(); mutations.close(); community.close(); sessions.invalidate() }
                database.close()
                context.deleteDatabase("$name.db")
                scope.cancel(); scope.coroutineContext.job.join(); file.delete()
            }
        }
    }
}

private fun postJson(image: String) = """{"id":41,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":"$image","width":640,"height":480},"preview":{"jpg":"$image"}},"tags":{"general":["cat","dog"]},"description":"","rating":"s","stats":{"score":{"total":20},"fav_count":0},"uploader_id":1,"pools":[],"flags":{"deleted":false}}"""
