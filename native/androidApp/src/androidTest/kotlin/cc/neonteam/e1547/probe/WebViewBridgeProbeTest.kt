package cc.neonteam.e1547.probe

import android.webkit.CookieManager
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import cc.neonteam.e1547.MainActivity
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@RunWith(AndroidJUnit4::class)
class WebViewBridgeProbeTest {
    @Test
    fun challengeWebViewUsesAppUserAgentAndExposesResponseCookies() {
        val userAgent = "e1547-native/0.1 Android P0 probe"
        LoopbackServer {
            ProbeResponse(
                "<html><body>Local challenge probe</body></html>".toByteArray(),
                "text/html",
                headers = mapOf("Set-Cookie" to "probe_clearance=fixture; Path=/; HttpOnly; SameSite=Lax"),
            )
        }.use { server ->
            val finished = CountDownLatch(1)
            var webView: WebView? = null
            ActivityScenario.launch(MainActivity::class.java).use { scenario ->
                scenario.onActivity { activity ->
                    webView = WebView(activity).apply {
                        settings.userAgentString = userAgent
                        webViewClient = object : WebViewClient() {
                            override fun onPageFinished(view: WebView, url: String) { finished.countDown() }
                        }
                        activity.setContentView(this)
                        loadUrl("${server.baseUrl}/challenge")
                    }
                }
                try {
                    assertTrue("WebView did not complete the local page", finished.await(15, TimeUnit.SECONDS))
                    val request = server.takeRequest()
                    assertEquals(userAgent, request.headers["user-agent"])
                    var cookie: String? = null
                    scenario.onActivity { cookie = CookieManager.getInstance().getCookie(server.baseUrl) }
                    assertTrue(cookie.orEmpty().contains("probe_clearance=fixture"))
                } finally {
                    scenario.onActivity {
                        CookieManager.getInstance().setCookie(server.baseUrl, "probe_clearance=; Max-Age=0; Path=/")
                        webView?.destroy()
                    }
                }
            }
        }
    }
}
