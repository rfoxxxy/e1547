package cc.neonteam.e1547.posts

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.unit.sp
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.lifecycle.SavedStateHandle
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.api.NativeSession
import cc.neonteam.e1547.core.files.*
import cc.neonteam.e1547.core.identity.*
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.follows.FollowRepository
import cc.neonteam.e1547.feature.history.HistoryRepository
import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.feature.tasks.*
import cc.neonteam.e1547.probe.*
import cc.neonteam.e1547.theme.E1547Theme
import e1547.api.ApiPost
import e1547.api.ApiPostSummary
import java.io.File
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class PostDetailSectionsTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    private val searches = CopyOnWriteArrayList<String>()
    private val galleries = CopyOnWriteArrayList<Pair<String, Long>>()
    private val loads = CopyOnWriteArrayList<Long>()

    @Test fun tagsShowCategoryStripesAndTheirStatusMarks() = withSession { session ->
        val post = ApiPost(41, null, null, emptyList(), tags = mapOf(
            "general" to listOf("blocked_tag", "notified_tag", "updated_tag", "saved_tag", "plain_tag"), "artist" to listOf("avoid_posting")))
        fun follow(expression: String, type: SavedExpressionType) = SavedExpressionRecord(identityId = "sections", expression = expression, type = type)
        val follows = listOf(follow("notified_tag", SavedExpressionType.NOTIFY), follow("updated_tag", SavedExpressionType.UPDATE),
            follow("saved_tag", SavedExpressionType.BOOKMARK), follow("blocked_tag", SavedExpressionType.BOOKMARK))
        for ((mode, colors) in listOf(ThemeMode.DARK to (0xFF9CC9F0 to 0xFFFFCA28), ThemeMode.LIGHT to (0xFF4A9BE0 to 0xFFF7B500))) {
            show(post, session, mode = mode, rules = listOf("blocked_tag", "young -rating:s"), follows = follows)
            compose.onNodeWithText("blocked tag").assertContentDescriptionEquals("Blacklisted")
            compose.onNodeWithText("notified tag").assertContentDescriptionEquals("Followed with notifications")
            compose.onNodeWithText("updated tag").assertContentDescriptionEquals("Followed")
            compose.onNodeWithText("saved tag").assertContentDescriptionEquals("Bookmarked")
            compose.onNodeWithText("plain tag").assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.ContentDescription))
            val stripes = compose.onAllNodesWithTag("tag_stripe", useUnmergedTree = true)
            stripes.assertCountEquals(6)
            assertEquals(mode.name, Color(colors.first), stripes[4].center())
            assertEquals(mode.name, Color(colors.second), stripes[5].center())
            assertTrue(stripes[0].fetchSemanticsNode().size.width > stripes[4].fetchSemanticsNode().size.width * 3)
        }
        compose.onNodeWithTag("artist_recommendations").assertDoesNotExist()
        assertTrue("A warning tag is not an artist", loads.isEmpty())
    }

    @Test fun emptyTagCategoriesAreNotShown() = withSession { session ->
        // Live e621 sends every category, empty ones as []; the reference lists only non-empty ones.
        val post = ApiPost(41, null, null, emptyList(), tags = mapOf("general" to listOf("solo"), "contributor" to emptyList(), "lore" to emptyList()))
        show(post, session)
        compose.onNodeWithText("general").assertExists()
        compose.onNodeWithText("contributor").assertDoesNotExist()
        compose.onNodeWithText("lore").assertDoesNotExist()
    }

    @Test fun longDescriptionsFoldUntilShowMore() = withSession { session ->
        val long = ApiPost(41, null, null, emptyList(), description = (1..60).joinToString("\n") { "Line $it" })
        show(long, session)
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Show more").fetchSemanticsNodes().isNotEmpty() }
        val fold = compose.onNodeWithTag("post_description_fold")
        val line = with(compose.density) { 20.sp.roundToPx() }
        assertEquals(15 * line, fold.fetchSemanticsNode().size.height)
        compose.onNodeWithText("Show more").performScrollTo().performClick()
        compose.onNodeWithText("Show less").assertExists()
        assertTrue(fold.fetchSemanticsNode().size.height > 50 * line)
        show(long.copy(description = (1..3).joinToString("\n") { "Line $it" }), session)
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Line 3", substring = true).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Show more").assertDoesNotExist()
    }

    @Test fun anExpandedDescriptionCanStillFoldAfterItsStateIsRestored() {
        compose.runOnUiThread { compose.activity.findViewById<android.view.ViewGroup>(android.R.id.content).removeAllViews() }
        val restoration = StateRestorationTester(compose)
        restoration.setContent { E1547Theme { Column(Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState())) {
            FoldedDescription { Text((1..60).joinToString("\n") { "Line $it" }, style = MaterialTheme.typography.bodyMedium) }
        } } }
        val fold = compose.onNodeWithTag("post_description_fold")
        val line = with(compose.density) { 20.sp.roundToPx() }
        compose.onNodeWithText("Show more").performScrollTo().performClick()
        compose.onNodeWithText("Show less").assertExists()
        restoration.emulateSavedInstanceStateRestore()
        assertTrue("The restored description stays expanded", fold.fetchSemanticsNode().size.height > 50 * line)
        compose.onNodeWithText("Show less").performScrollTo().performClick()
        compose.waitForIdle()
        assertEquals(15 * line, fold.fetchSemanticsNode().size.height)
        compose.onNodeWithText("Show more").assertExists()
    }

    @Test fun artistRecommendationsHideBlacklistedTilesAndOpenTheirGallery() = withSession { session ->
        val state = mutableStateOf<RecommendationState?>(RecommendationState.Loading)
        show(ApiPost(41, null, null, emptyList(), tags = mapOf("artist" to listOf("zebra", "sound_warning"))), session, rules = listOf("blocked"), recommendations = state)
        compose.onNodeWithText("From the artist").assertExists()
        compose.onAllNodesWithContentDescription("Open post", substring = true).assertCountEquals(0)
        assertEquals(listOf(41L), loads)
        state.value = RecommendationState.Loaded(listOf(summary(1, "cat"), summary(2, "blocked"), summary(3, "fox")))
        compose.onNodeWithContentDescription("Open post 1").assertExists()
        compose.onNodeWithContentDescription("Open post 2").assertDoesNotExist()
        compose.onNodeWithContentDescription("Open post 3").performScrollTo().performClick()
        assertEquals(listOf("id:1,3" to 3L), galleries)
        compose.onNodeWithText("See all").performScrollTo().performClick()
        assertEquals(listOf("zebra"), searches)
        state.value = RecommendationState.Loaded(listOf(summary(2, "blocked")))
        compose.onNodeWithText("From the artist").assertDoesNotExist()
        state.value = RecommendationState.Failed
        compose.onNodeWithText("From the artist").assertDoesNotExist()
    }

    @Test fun childLinksOpenTheParentsGallery() = withSession { session ->
        show(ApiPost(40, null, null, emptyList(), children = listOf(41, 42)), session)
        compose.onNodeWithText("Child #42").performScrollTo().performClick()
        assertEquals(listOf("parent:40 order:id" to 42L), galleries)
    }

    @Test fun childGallerySwipesBetweenVisibleSiblings() = withGallery("parent:40 order:id", open = 43, blacklist = "dog") { requests, detail ->
        compose.waitUntil(10_000) { detail.state.value.posts.isNotEmpty() && !detail.state.value.loading }
        assertEquals("The blacklisted sibling is skipped", listOf(41L, 43L), detail.state.value.posts.map { it.id })
        assertTrue(requests.any { it.contains("parent%3A40") || it.contains("parent:40") })
        compose.onNodeWithContentDescription("Open post 43").assertIsDisplayed()
        compose.onRoot().performTouchInput { swipeRight() }
        compose.waitUntil(5_000) { detail.state.value.selectedId == 41L }
        compose.onNodeWithContentDescription("Open post 41").assertIsDisplayed()
    }

    @Test fun recommendationGalleryKeepsTheRecommendedOrder() = withGallery("id:43,41,42", open = 41) { _, detail ->
        compose.waitUntil(10_000) { detail.state.value.posts.size == 3 && !detail.state.value.loading }
        assertEquals(listOf(43L, 41L, 42L), detail.state.value.posts.map { it.id })
        compose.onNodeWithContentDescription("Open post 41").assertIsDisplayed()
    }

    @Test fun aPostOutsideItsGalleryStillOpensAlone() = withGallery("parent:40 order:id", open = 44) { _, detail ->
        compose.waitUntil(10_000) { detail.state.value.posts.map { it.id } == listOf(44L) && !detail.state.value.loading }
        compose.onNodeWithContentDescription("Open post 44").assertIsDisplayed()
    }

    private fun SemanticsNodeInteraction.center(): Color {
        val pixels = performScrollTo().captureToImage().toPixelMap()
        return pixels[pixels.width / 2, pixels.height / 2]
    }

    private fun summary(id: Long, vararg tags: String) = ApiPostSummary(id, null, null, null, 10, 10, "png", 1, tags.toList(), "s", 1, "uploader", "",
        0, 0, false, 0, false, emptyList())

    private fun withSession(block: (NativeSession) -> Unit) {
        val sessions = ApiSessionProvider()
        try { block(sessions.replace(IdentitySummary("sections", "http://127.0.0.1", "", 0), IdentitySecrets())) } finally { sessions.invalidate() }
    }

    private fun show(post: ApiPost, session: NativeSession, mode: ThemeMode = ThemeMode.DARK, rules: List<String> = emptyList(),
        follows: List<SavedExpressionRecord> = emptyList(), recommendations: MutableState<RecommendationState?> = mutableStateOf(null)) {
        compose.runOnUiThread { compose.activity.setContent { E1547Theme(mode) {
            Box(Modifier.fillMaxSize().safeDrawingPadding()) {
                DetailPage(post, session, current = true, fullscreen = false, chrome = true, muted = true, onMuted = {},
                    qualityPixels = 0, initialPosition = 0, onPosition = {}, hidden = false, rulesLoading = false, onAllow = {},
                    onFullscreen = {}, onChrome = {}, onOpenPost = {}, onSearch = { searches += it }, onOpenLink = {},
                    rules = rules, follows = follows, recommendations = recommendations.value, onLoadRecommendations = { loads += post.id },
                    onOpenGallery = { query, id -> galleries += query to id }, actionContent = {}, onEdit = {}, onTagInfo = {}, onReport = {})
            }
        } } }
        compose.waitForIdle()
    }

    private fun withGallery(query: String, open: Long, blacklist: String = "", block: (List<String>, PostDetailViewModel) -> Unit): Unit = runBlocking {
        val context = compose.activity
        val name = "gallery-${UUID.randomUUID()}"
        val database = AppDatabase.open(context, "$name.db")
        val file = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
        val sessions = ApiSessionProvider()
        val posts = PostsRepository()
        val mutations = PostMutations(sessions, posts)
        val requests = CopyOnWriteArrayList<String>()
        val bytes = context.assets.open("media/sample.jpg").use { it.readBytes() }
        LoopbackServer { request ->
            requests += request.path
            val uri = android.net.Uri.parse(request.path)
            val host = request.headers.getValue("host")
            when {
                uri.path?.startsWith("/image-") == true -> ProbeResponse(bytes, "image/jpeg")
                uri.path == "/posts.json" -> {
                    val records = if (uri.getQueryParameter("page") == "1") (41L..43L).joinToString(",") { galleryPostJson(it, host) } else ""
                    ProbeResponse("{\"posts\":[$records]}".toByteArray())
                }
                uri.path?.startsWith("/posts/") == true -> {
                    val id = requireNotNull(uri.path).substringAfterLast('/').substringBefore('.').toLong()
                    ProbeResponse("{\"post\":${galleryPostJson(id, host)}}".toByteArray())
                }
                else -> ProbeResponse("[]".toByteArray())
            }
        }.use { server ->
            try {
                database.identities().create(IdentityRecord(name, server.baseUrl, encryptedSecrets = byteArrayOf(1)),
                    AccountPreferences(name, blacklist = blacklist, trimHistory = false))
                val identities = IdentityRepository(database.identities(), SecretVault(), globals)
                val history = HistoryRepository(database)
                val downloads = DownloadService(context)
                val exporter = MediaExporter(context)
                val tasks = TaskRepository(database, globals, exporter,
                    TaskRunner(database, identities, globals, downloads, exporter, PostWriteLocks(), sessions, posts), TaskScheduler(context))
                val shares = FileShareService(context, downloads, ShareCache(context))
                lateinit var detail: PostDetailViewModel
                compose.runOnUiThread {
                    sessions.replace(IdentitySummary(name, server.baseUrl, "", 0), IdentitySecrets())
                    detail = PostDetailViewModel(sessions, identities, posts, mutations, globals, SavedStateHandle(), history, tasks, shares, FollowRepository(database))
                    context.viewModelStore.put("$name:post:$open:$query", detail)
                    context.setContent { E1547Theme { Box(Modifier.fillMaxSize().safeDrawingPadding()) {
                        PostDetailScreen(name, open, false, {}, {}, {}, {}, {}, onClose = {}, onSignIn = {}, onEdit = {}, gallery = query)
                    } } }
                }
                block(requests, detail)
            } finally {
                compose.runOnUiThread { context.setContent {}; context.viewModelStore.clear(); mutations.close(); sessions.invalidate() }
                database.close()
                context.deleteDatabase("$name.db")
                scope.cancel(); scope.coroutineContext.job.join(); file.delete()
            }
        }
    }
}

private fun galleryPostJson(id: Long, host: String) = """{"id":$id,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":"http://$host/image-$id.jpg","width":640,"height":480},"preview":{"jpg":"http://$host/image-$id.jpg"}},"tags":{"general":["${if (id == 42L) "dog" else "cat"}"]},"description":"","rating":"s","stats":{"score":{"total":20},"fav_count":0},"uploader_id":1,"pools":[],"relationships":{"parent_id":40},"flags":{"deleted":false}}"""
