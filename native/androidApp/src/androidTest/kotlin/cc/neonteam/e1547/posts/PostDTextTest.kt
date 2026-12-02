package cc.neonteam.e1547.posts

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.identity.IdentitySecrets
import cc.neonteam.e1547.core.storage.IdentitySummary
import cc.neonteam.e1547.feature.posts.PostDText
import cc.neonteam.e1547.probe.LoopbackServer
import cc.neonteam.e1547.probe.MediaProbeActivity
import cc.neonteam.e1547.probe.ProbeResponse
import cc.neonteam.e1547.theme.E1547Theme
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class PostDTextTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()
    @Test fun thumbnailMediaWaitsForAccountRulesAndNeverLoadsABlacklistedPost() {
        val requests = CopyOnWriteArrayList<String>()
        val rules = mutableStateOf<List<String>?>(null)
        val sessions = ApiSessionProvider()
        val bytes = compose.activity.assets.open("media/sample.jpg").use { it.readBytes() }
        lateinit var server: LoopbackServer
        server = LoopbackServer { request ->
            requests += request.path
            if (request.path == "/image.jpg") ProbeResponse(bytes, "image/jpeg")
            else ProbeResponse("""{"post":{"id":42,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":"${server.baseUrl}/image.jpg","width":640,"height":480},"preview":{"jpg":"${server.baseUrl}/image.jpg"}},"tags":{"general":["gore"]},"rating":"s","stats":{"score":{"total":20},"fav_count":0},"uploader_id":1,"pools":[],"flags":{"deleted":false}}}""".toByteArray())
        }
        server.use {
            try {
                val session = sessions.replace(IdentitySummary("fixture", server.baseUrl, "", 0), IdentitySecrets())
                compose.runOnUiThread { compose.activity.setContent { E1547Theme {
                    Box(Modifier.fillMaxSize().safeDrawingPadding()) { PostDText("thumb #42", session, rules.value, {}) }
                } } }
                compose.waitUntil(10_000) { requests.any { it.substringBefore('?') == "/posts/42.json" } }
                assertFalse(requests.contains("/image.jpg"))
                compose.runOnIdle { rules.value = listOf("gore") }
                compose.waitUntil(10_000) { compose.onAllNodesWithText("Hidden by your blacklist").fetchSemanticsNodes().isNotEmpty() }
                assertFalse("Blacklisted thumbnails must not request media", requests.contains("/image.jpg"))
                compose.runOnIdle { rules.value = emptyList() }
                compose.waitUntil(10_000) { requests.contains("/image.jpg") }
            } finally { sessions.invalidate() }
        }
    }
}
