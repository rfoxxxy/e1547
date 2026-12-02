package cc.neonteam.e1547.pools

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.lifecycle.SavedStateHandle
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.identity.*
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.history.HistoryRepository
import cc.neonteam.e1547.feature.pools.PoolScreen
import cc.neonteam.e1547.feature.pools.PoolsViewModel
import cc.neonteam.e1547.probe.*
import cc.neonteam.e1547.theme.E1547Theme
import java.io.File
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class PoolCardsTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun poolCardsShowTheFirstPostAsCoverAndHideBlacklistedCovers() = runBlocking {
        val context = compose.activity
        val name = "pool-cards-${UUID.randomUUID()}"
        val database = AppDatabase.open(context, "$name.db")
        val file = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
        val sessions = ApiSessionProvider()
        val tags = CopyOnWriteArrayList<String>()
        val images = CopyOnWriteArrayList<String>()
        val bytes = context.assets.open("media/sample.jpg").use { it.readBytes() }
        LoopbackServer { request ->
            val uri = android.net.Uri.parse(request.path)
            val host = "http://${request.headers["host"]}"
            when (uri.path) {
                "/pools.json" -> ProbeResponse((if (uri.getQueryParameter("page") == "1") """[
                    {"id":1,"name":"visible_cover","description":"","post_ids":[41,42],"post_count":2,"is_active":true},
                    {"id":2,"name":"blacklisted_cover","description":"","post_ids":[42,41],"post_count":2,"is_active":true},
                    {"id":3,"name":"no_posts","description":"","post_ids":[],"post_count":0,"is_active":true}]""" else "[]").toByteArray())
                "/posts.json" -> {
                    tags.add(uri.getQueryParameter("tags").orEmpty())
                    ProbeResponse("""{"posts":[${postJson(41, "cat", "$host/41.jpg")},${postJson(42, "dog", "$host/42.jpg")}]}""".toByteArray())
                }
                "/41.jpg", "/42.jpg" -> { images.add(uri.path.orEmpty()); ProbeResponse(bytes, "image/jpeg") }
                else -> ProbeResponse("[]".toByteArray())
            }
        }.use { server ->
            try {
                database.identities().create(IdentityRecord(name, server.baseUrl, encryptedSecrets = byteArrayOf(1)), AccountPreferences(name, blacklist = "dog"))
                val identities = IdentityRepository(database.identities(), SecretVault(), globals)
                compose.runOnUiThread {
                    sessions.replace(IdentitySummary(name, server.baseUrl, "", 0), IdentitySecrets())
                    context.viewModelStore.put("$name:pool:null:{}", PoolsViewModel(sessions, SavedStateHandle(), identities, HistoryRepository(database), globals))
                    context.setContent { E1547Theme { Box(Modifier.fillMaxSize().safeDrawingPadding()) {
                        PoolScreen(name, null, onOpen = {}, onRead = {}, onOpenLink = {}, onChallenge = {})
                    } } }
                }
                compose.waitUntil(10_000) { images.isNotEmpty() && compose.onAllNodesWithContentDescription("Cover hidden by blacklist").fetchSemanticsNodes().isNotEmpty() }
                assertEquals("Covers are fetched once per page, hidden posts included", listOf("id:41,42 status:any"), tags)
                compose.onNodeWithText("visible cover").assertExists()
                compose.onNodeWithText("no posts").assertExists()
                compose.onAllNodesWithText("2 posts").assertCountEquals(2)
                compose.onAllNodesWithContentDescription("Cover hidden by blacklist").assertCountEquals(1)
                compose.waitForIdle()
                assertEquals("Only the visible pool's first post is loaded as a cover", setOf("/41.jpg"), images.toSet())
            } finally {
                compose.runOnUiThread { context.setContent {}; context.viewModelStore.clear(); sessions.invalidate() }
                database.close()
                context.deleteDatabase("$name.db")
                scope.cancel(); scope.coroutineContext.job.join(); file.delete()
            }
        }
    }
}

private fun postJson(id: Long, tag: String, image: String) = """{"id":$id,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":"$image","width":640,"height":480},"preview":{"jpg":"$image"}},"tags":{"general":["$tag"]},"description":"","rating":"s","stats":{"score":{"total":1},"fav_count":0},"uploader_id":1,"pools":[],"flags":{"deleted":false}}"""
