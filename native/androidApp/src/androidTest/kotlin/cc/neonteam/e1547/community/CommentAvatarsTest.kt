package cc.neonteam.e1547.community

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.identity.*
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.community.*
import cc.neonteam.e1547.feature.history.HistoryRepository
import cc.neonteam.e1547.feature.posts.PostsRepository
import cc.neonteam.e1547.probe.*
import cc.neonteam.e1547.theme.E1547Theme
import java.io.File
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class CommentAvatarsTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun authorAvatarsArriveInOneBatchPerPageAndRespectTheBlacklist() = runBlocking {
        val context = compose.activity
        val name = "comment-avatars-${UUID.randomUUID()}"
        val database = AppDatabase.open(context, "$name.db")
        val file = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
        val sessions = ApiSessionProvider()
        val community = CommunityMutations(sessions, PostsRepository())
        val userLookups = CopyOnWriteArrayList<String>()
        val postLookups = CopyOnWriteArrayList<String>()
        val images = CopyOnWriteArrayList<String>()
        val bytes = context.assets.open("media/sample.jpg").use { it.readBytes() }
        // Users 7 and 10 share avatar post 70; user 8 has none; user 9's avatar post is blacklisted.
        val avatars = mapOf(7L to 70L, 8L to null, 9L to 90L, 10L to 70L)
        LoopbackServer { request ->
            val uri = android.net.Uri.parse(request.path)
            val host = "http://${request.headers["host"]}"
            when (uri.path) {
                "/comments.json" -> ProbeResponse((if (uri.getQueryParameter("page") == "1")
                    "[${comment(1, 7)},${comment(2, 8)},${comment(3, 7)},${comment(4, 9)}]"
                    else if (uri.getQueryParameter("page") == "2") "[${comment(5, 7)},${comment(6, 10)}]" else "[]").toByteArray())
                "/users.json" -> {
                    val ids = uri.getQueryParameter("search[id]").orEmpty()
                    userLookups.add(ids + " limit=" + uri.getQueryParameter("limit"))
                    ProbeResponse(ids.split(',').mapNotNull { it.toLongOrNull() }.joinToString(",", "[", "]") { id ->
                        """{"id":$id,"name":"author_$id","avatar_id":${avatars[id]},"has_cropped_avatar":false,"created_at":"2020-01-01T00:00:00.000Z","level_string":"Member"}"""
                    }.toByteArray())
                }
                "/posts.json" -> {
                    postLookups.add(uri.getQueryParameter("tags").orEmpty())
                    ProbeResponse("""{"posts":[${postJson(70, "cat", "$host/70.jpg")},${postJson(90, "dog", "$host/90.jpg")}]}""".toByteArray())
                }
                "/70.jpg", "/90.jpg" -> { images.add(uri.path.orEmpty()); ProbeResponse(bytes, "image/jpeg") }
                else -> ProbeResponse("[]".toByteArray())
            }
        }.use { server ->
            try {
                database.identities().create(IdentityRecord(name, server.baseUrl, encryptedSecrets = byteArrayOf(1)), AccountPreferences(name, blacklist = "dog"))
                val identities = IdentityRepository(database.identities(), SecretVault(), globals)
                lateinit var model: ConversationViewModel
                compose.runOnUiThread {
                    sessions.replace(IdentitySummary(name, server.baseUrl, "", 0), IdentitySecrets())
                    model = ConversationViewModel(sessions, identities, community, HistoryRepository(database))
                    context.viewModelStore.put("$name:conversation:${ConversationKind.COMMENTS}:null", model)
                    context.setContent { E1547Theme { Box(Modifier.fillMaxSize().safeDrawingPadding()) {
                        ConversationScreen(name, ConversationKind.COMMENTS, null, {}, {}, {}, {}, {})
                    } } }
                }
                compose.waitUntil(10_000) { postLookups.isNotEmpty() && images.isNotEmpty() && model.avatars.value.settledPosts.isNotEmpty() }
                compose.onAllNodesWithText("author_7").assertCountEquals(2)
                assertEquals("One user lookup for the page's distinct authors", listOf("7,8,9 limit=3"), userLookups)
                assertEquals("One post lookup for their distinct avatars, hidden posts included", listOf("id:70,90 status:any"), postLookups)

                compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("Load more"))
                compose.onNodeWithText("Load more").performClick()
                compose.waitUntil(10_000) { compose.onAllNodesWithText("author_10").fetchSemanticsNodes().isNotEmpty() && userLookups.size == 2 }
                compose.waitForIdle()
                assertEquals("A later page asks only for authors it has not seen", listOf("7,8,9 limit=3", "10 limit=1"), userLookups)
                assertEquals("An avatar post already fetched is not fetched again", 1, postLookups.size)
                compose.runOnIdle {
                    val book = model.avatars.value
                    val rules = listOf("dog")
                    assertTrue(CommunityAvatars.resolve(10, book, rules) is AvatarState.Image)
                    assertEquals(AvatarState.None, CommunityAvatars.resolve(8, book, rules))
                    assertEquals(AvatarState.None, CommunityAvatars.resolve(9, book, rules))
                }
                assertEquals("Only the visible avatar is downloaded", setOf("/70.jpg"), images.toSet())
            } finally {
                compose.runOnUiThread { context.setContent {}; context.viewModelStore.clear(); community.close(); sessions.invalidate() }
                database.close()
                context.deleteDatabase("$name.db")
                scope.cancel(); scope.coroutineContext.job.join(); file.delete()
            }
        }
    }
}

class CommentAvatarRetryTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun anAvatarWhosePostLookupFailedIsAskedAgainByTheNextPage() = runBlocking {
        val context = compose.activity
        val name = "comment-avatar-retry-${UUID.randomUUID()}"
        val database = AppDatabase.open(context, "$name.db")
        val file = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
        val sessions = ApiSessionProvider()
        val community = CommunityMutations(sessions, PostsRepository())
        val postLookups = CopyOnWriteArrayList<String>()
        // Author 7's avatar post lookup fails once; page 2 only has author 10, who has no avatar.
        val avatars = mapOf(7L to 70L, 10L to null)
        LoopbackServer { request ->
            val uri = android.net.Uri.parse(request.path)
            when (uri.path) {
                "/comments.json" -> ProbeResponse(when (uri.getQueryParameter("page")) {
                    "1" -> "[${comment(1, 7)}]"; "2" -> "[${comment(2, 10)}]"; else -> "[]" }.toByteArray())
                "/users.json" -> ProbeResponse(uri.getQueryParameter("search[id]").orEmpty().split(',').mapNotNull { it.toLongOrNull() }
                    .joinToString(",", "[", "]") { id ->
                        """{"id":$id,"name":"author_$id","avatar_id":${avatars[id]},"has_cropped_avatar":false,"created_at":"2020-01-01T00:00:00.000Z","level_string":"Member"}"""
                    }.toByteArray())
                "/posts.json" -> {
                    postLookups.add(uri.getQueryParameter("tags").orEmpty())
                    if (postLookups.size == 1) ProbeResponse("{}".toByteArray(), status = "500 Internal Server Error")
                    else ProbeResponse("""{"posts":[${postJson(70, "cat", "http://${request.headers["host"]}/70.jpg")}]}""".toByteArray())
                }
                else -> ProbeResponse("[]".toByteArray())
            }
        }.use { server ->
            try {
                database.identities().create(IdentityRecord(name, server.baseUrl, encryptedSecrets = byteArrayOf(1)), AccountPreferences(name))
                val identities = IdentityRepository(database.identities(), SecretVault(), globals)
                lateinit var model: ConversationViewModel
                compose.runOnUiThread {
                    sessions.replace(IdentitySummary(name, server.baseUrl, "", 0), IdentitySecrets())
                    model = ConversationViewModel(sessions, identities, community, HistoryRepository(database))
                    context.viewModelStore.put("$name:conversation:${ConversationKind.COMMENTS}:null", model)
                    model.initialize(ConversationKind.COMMENTS, null)
                }
                compose.waitUntil(10_000) { postLookups.size == 1 && model.avatars.value.settledUsers.contains(7L) && !model.state.value.loading }
                compose.waitForIdle()
                assertEquals(AvatarState.Loading, CommunityAvatars.resolve(7, model.avatars.value, emptyList()))
                compose.runOnUiThread { model.more() }
                compose.waitUntil(10_000) { model.avatars.value.settledUsers.contains(10L) }
                runCatching { compose.waitUntil(5_000) { model.avatars.value.settledPosts.contains(70L) } }
                assertEquals("The failed avatar post is asked for again", listOf("id:70 status:any", "id:70 status:any"), postLookups)
                assertTrue(CommunityAvatars.resolve(7, model.avatars.value, emptyList()) is AvatarState.Image)
            } finally {
                compose.runOnUiThread { context.viewModelStore.clear(); community.close(); sessions.invalidate() }
                database.close()
                context.deleteDatabase("$name.db")
                scope.cancel(); scope.coroutineContext.job.join(); file.delete()
            }
        }
    }
}

private fun comment(id: Long, author: Long) =
    """{"id":$id,"post_id":5,"body":"Comment $id","created_at":"2024-01-0${id}T00:00:00.000Z","creator_id":$author,"creator_name":"author_$author","score":0}"""

private fun postJson(id: Long, tag: String, image: String) = """{"id":$id,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":"$image","width":640,"height":480},"preview":{"jpg":"$image"}},"tags":{"general":["$tag"]},"description":"","rating":"s","stats":{"score":{"total":1},"fav_count":0},"uploader_id":1,"pools":[],"flags":{"deleted":false}}"""
