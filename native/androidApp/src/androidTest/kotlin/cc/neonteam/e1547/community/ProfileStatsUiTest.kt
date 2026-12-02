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
import cc.neonteam.e1547.feature.follows.FollowSync
import cc.neonteam.e1547.feature.history.HistoryRepository
import cc.neonteam.e1547.feature.posts.PostsRepository
import cc.neonteam.e1547.probe.*
import cc.neonteam.e1547.theme.E1547Theme
import java.io.File
import java.util.UUID
import kotlinx.coroutines.*
import org.junit.Rule
import org.junit.Test

class ProfileStatsUiTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun aProfileListsWhatTheServerKnowsOfItsUserAndLeavesOutEmptyCounts() = runBlocking {
        val context = compose.activity
        val name = "profile-stats-${UUID.randomUUID()}"
        val database = AppDatabase.open(context, "$name.db")
        val file = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
        val sessions = ApiSessionProvider()
        val community = CommunityMutations(sessions, PostsRepository())
        LoopbackServer { request ->
            when (android.net.Uri.parse(request.path).path) {
                "/users/uploader.json" -> ProbeResponse("""{"id":7,"name":"uploader","created_at":"2020-01-01T00:00:00.000Z","level_string":"Member",
                    "post_upload_count":1,"favorite_count":2,"post_update_count":0,"forum_post_count":0,"comment_count":0,
                    "pool_version_count":0,"wiki_page_version_count":31,"upload_karma":12,"upload_slots":7,
                    "positive_feedback_count":3,"negative_feedback_count":1,"can_approve_posts":true,"is_verified":false}""".toByteArray())
                else -> ProbeResponse("[]".toByteArray())
            }
        }.use { server ->
            try {
                database.identities().create(IdentityRecord(name, server.baseUrl, encryptedSecrets = byteArrayOf(1)), AccountPreferences(name))
                val identities = IdentityRepository(database.identities(), SecretVault(), globals)
                compose.runOnUiThread {
                    sessions.replace(IdentitySummary(name, server.baseUrl, "", 0), IdentitySecrets())
                    context.viewModelStore.put("$name:discovery:USER:uploader", DiscoveryViewModel(sessions, identities,
                        database.savedExpressions(), community, HistoryRepository(database), FollowSync(database, identities)))
                    context.setContent { E1547Theme { Box(Modifier.fillMaxSize().safeDrawingPadding()) {
                        DiscoveryScreen(name, DiscoveryKind.USER, "uploader", {}, {}, {}, {}, {})
                    } } }
                }
                compose.waitUntil(10_000) { compose.onAllNodesWithText("Member").fetchSemanticsNodes().isNotEmpty() }
                val list = compose.onNode(hasScrollToNodeAction())
                fun shown(label: String, value: String) {
                    list.performScrollToNode(hasText(label))
                    compose.onNodeWithText(label).assertIsDisplayed()
                    compose.onNodeWithText(value).assertIsDisplayed()
                }
                shown("Wiki edits", "31")
                shown("Upload karma", "12")
                shown("Upload slots", "7")
                shown("Feedback", "3 positive, 0 neutral, 1 negative")
                shown("Permissions", "Approve posts")
                shown("Status", "Unactivated")
                compose.onNodeWithText("Pool edits").assertDoesNotExist()
                compose.onNodeWithText("Note edits").assertDoesNotExist()
            } finally {
                compose.runOnUiThread { context.setContent {}; context.viewModelStore.clear(); community.close(); sessions.invalidate() }
                database.close()
                context.deleteDatabase("$name.db")
                scope.cancel(); scope.coroutineContext.job.join(); file.delete()
            }
        }
    }
}
