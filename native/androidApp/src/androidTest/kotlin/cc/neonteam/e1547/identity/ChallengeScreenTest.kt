package cc.neonteam.e1547.identity

import android.webkit.CookieManager
import androidx.activity.compose.setContent
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.performClick
import cc.neonteam.e1547.ChallengeTarget
import cc.neonteam.e1547.R
import cc.neonteam.e1547.feature.identity.ChallengeScreen
import cc.neonteam.e1547.probe.LoopbackServer
import cc.neonteam.e1547.probe.MediaProbeActivity
import cc.neonteam.e1547.probe.ProbeResponse
import cc.neonteam.e1547.theme.E1547Theme
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class ChallengeScreenTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()
    @Test fun productBrowserUsesMatchingUaAndIsolatesAndCleansItsCookieJar() {
        LoopbackServer { ProbeResponse("<html><body>Verified</body></html>".toByteArray(), "text/html",
            headers = mapOf("Set-Cookie" to "cf_clearance=approved; Path=/; HttpOnly; SameSite=Lax")) }.use { server ->
            val seeded = CountDownLatch(1)
            compose.runOnUiThread {
                CookieManager.getInstance().setCookie(server.baseUrl, "other_account=must_not_escape; Path=/") { seeded.countDown() }
            }
            assertTrue(seeded.await(5, TimeUnit.SECONDS))
            val visible = mutableStateOf(true)
            var captured: String? = null
            compose.runOnUiThread {
                compose.activity.setContent {
                    E1547Theme {
                        if (visible.value) ChallengeScreen(ChallengeTarget("account", server.baseUrl, null, false, "e1547-custom-UA"),
                            onDismiss = { visible.value = false }, onComplete = { captured = it; visible.value = false })
                    }
                }
            }
            compose.waitUntil(15_000) { compose.onAllNodesWithTag("challenge_browser").fetchSemanticsNodes().isNotEmpty() }
            val request = server.takeRequest()
            assertEquals("e1547-custom-UA", request.headers["user-agent"])
            assertFalse(request.headers["cookie"].orEmpty().contains("other_account"))
            compose.waitUntil(15_000) { CookieManager.getInstance().getCookie(server.baseUrl).orEmpty().contains("cf_clearance=approved") }
            compose.onNodeWithText(compose.activity.getString(R.string.action_done)).performClick()
            assertTrue(captured.orEmpty().contains("cf_clearance=approved"))
            compose.waitUntil(10_000) { CookieManager.getInstance().getCookie(server.baseUrl).isNullOrEmpty() }
        }
    }
}
