package cc.neonteam.e1547.community

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Surface
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.lifecycle.SavedStateHandle
import androidx.test.platform.app.InstrumentationRegistry
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.identity.*
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.community.*
import cc.neonteam.e1547.feature.posts.PostsRepository
import cc.neonteam.e1547.probe.*
import cc.neonteam.e1547.theme.E1547Theme
import e1547.api.ApiPost
import java.net.URLDecoder
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class ReportPreviewTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    private fun withReport(
        target: ReportTarget,
        deleted: Boolean = false,
        available: Boolean = true,
        blacklist: String = "",
        confirmedFavorite: Boolean = false,
        brokenPreview: Boolean = false,
        block: (ReportViewModel, List<ProbeRequest>, AtomicBoolean) -> Unit,
    ) {
        val requests = CopyOnWriteArrayList<ProbeRequest>()
        val failWrite = AtomicBoolean(true)
        val context = compose.activity
        val bytes = context.assets.open("media/sample.jpg").use { it.readBytes() }
        lateinit var server: LoopbackServer
        server = LoopbackServer { request ->
            requests += request
            when {
                request.path.startsWith("/preview/") -> ProbeResponse(if (brokenPreview) "invalid image".toByteArray() else bytes, "image/jpeg")
                request.method == "POST" -> ProbeResponse("{}".toByteArray(), status = when {
                    failWrite.get() -> "503 Unavailable"
                    request.path.substringBefore('?') == "/tickets" -> "302 Found"
                    else -> "200 OK"
                })
                else -> {
                    val url = if (available) "\"${server.baseUrl}/preview/${target.id}.jpg\"" else "null"
                    val favorite = if (confirmedFavorite) "" else "\"is_favorited\":false,"
                    ProbeResponse("""{"post":{"id":${target.id},"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":$url,"width":640,"height":480},"preview":{"jpg":$url}},"tags":{"general":["cat"]},"description":"","rating":"s","stats":{$favorite"score":{"total":20},"fav_count":0},"uploader_id":1,"pools":[],"flags":{"deleted":$deleted}}}""".toByteArray())
                }
            }
        }
        server.use {
            val name = "report-${UUID.randomUUID()}.db"
            val database = AppDatabase.open(context, name)
            val sessions = ApiSessionProvider()
            val repository = PostsRepository()
            var mutations: CommunityMutations? = null
            try {
                runBlocking { database.identities().create(IdentityRecord("fixture", server.baseUrl, "reader", byteArrayOf(1)), AccountPreferences("fixture", blacklist = blacklist)) }
                lateinit var model: ReportViewModel
                compose.runOnUiThread {
                    val session = sessions.replace(IdentitySummary("fixture", server.baseUrl, "reader", 0), IdentitySecrets(apiKey = "test-key"))
                    if (confirmedFavorite) {
                        val version = repository.requestVersion(session)
                        repository.acceptRemote(session, listOf(ApiPost(target.id, null, null, emptyList(), favorited = true)), version)
                    }
                    val coordinator = CommunityMutations(sessions, repository).also { mutations = it }
                    model = ReportViewModel(sessions, coordinator, SavedStateHandle(), IdentityRepository(database.identities(), SecretVault(), GlobalPreferences(context)), repository)
                    compose.activity.viewModelStore.put("fixture:report:$target", model)
                    compose.activity.setContent { E1547Theme {
                        Surface(Modifier.fillMaxSize()) {
                            Box(Modifier.fillMaxSize().safeDrawingPadding()) { ReportScreen("fixture", target, {}, {}, {}, {}) }
                        }
                    } }
                }
                compose.waitUntil(10_000) { model.state.value.ready && !model.state.value.loading }
                block(model, requests, failWrite)
            } finally {
                compose.runOnUiThread { compose.activity.setContent {}; compose.activity.viewModelStore.clear(); mutations?.close(); sessions.invalidate() }
                database.close(); context.deleteDatabase(name)
            }
        }
    }

    @Test fun emptyDescriptionReportRendersTargetPreview() = withReport(ReportTarget("post", 42)) { _, requests, _ ->
        compose.onNodeWithText("Target #42").assertIsDisplayed()
        assertLoadedPreview(42)
        compose.waitUntil(10_000) { requests.any { it.path == "/preview/42.jpg" } }
    }

    @Test fun emptyDescriptionFlagRendersTargetPreview() = withReport(ReportTarget("post", 73, deletionFlag = true)) { _, requests, _ ->
        compose.onNodeWithText("Target #73").assertIsDisplayed()
        assertLoadedPreview(73)
        compose.waitUntil(10_000) { requests.any { it.path == "/preview/73.jpg" } }
    }

    @Test fun restrictedTargetsNeverFetchMedia() {
        listOf(false, true).forEach { flag ->
            listOf("Deleted", "Media unavailable", "Hidden by your blacklist").forEach { status ->
                withReport(ReportTarget("post", 42, flag), deleted = status == "Deleted",
                    available = status != "Media unavailable", blacklist = if (status == "Hidden by your blacklist") "cat" else "") { _, requests, _ ->
                    compose.waitUntil(10_000) { compose.onAllNodesWithText(status).fetchSemanticsNodes().isNotEmpty() }
                    compose.onNodeWithText(status).assertIsDisplayed()
                    compose.onNodeWithContentDescription("Post #42").assertDoesNotExist()
                    assertFalse("Restricted previews must not request media", requests.any { it.path.startsWith("/preview/") })
                }
            }
            // An omitted favorite field must preserve a confirmed favorite from the
            // shared post repository when evaluating a favorite blacklist rule.
            withReport(ReportTarget("post", 42, flag), blacklist = "fav:reader", confirmedFavorite = true) { _, requests, _ ->
                compose.waitUntil(10_000) { compose.onAllNodesWithText("Hidden by your blacklist").fetchSemanticsNodes().isNotEmpty() }
                compose.onNodeWithText("Hidden by your blacklist").assertIsDisplayed()
                assertFalse(requests.any { it.path.startsWith("/preview/") })
            }
        }
    }

    @Test fun failedReportRetainsDraftAndExactTarget() = withReport(ReportTarget("post", 42)) { model, requests, failWrite ->
        compose.onNodeWithText("Category: Choose a reason").performScrollTo().performClick()
        compose.onNodeWithText("Tags").performClick()
        compose.onNode(hasSetTextAction()).performScrollTo().performClick().performTextInput("Retained report draft")
        holdForVisualCheck()
        compose.onNodeWithText("Report", substring = false).assertIsDisplayed().performClick()
        compose.waitUntil(10_000) { model.state.value.error != null && !model.state.value.saving }
        compose.runOnIdle {
            assertEquals("Retained report draft", model.state.value.reason)
            assertEquals(1, model.state.value.category)
            assertFalse(model.state.value.saved)
        }
        compose.onNode(hasSetTextAction()).performScrollTo().assertTextContains("Retained report draft")
        compose.onNodeWithText("Category: Tags").performScrollTo().assertIsDisplayed()
        assertEquals(1, requests.count { it.method == "POST" })
        failWrite.set(false)
        compose.onNodeWithText("Report", substring = false).performClick()
        compose.waitUntil(10_000) { model.state.value.saved && !model.state.value.saving }
        val writes = requests.filter { it.method == "POST" }
        assertEquals(2, writes.size)
        writes.forEach { request ->
            assertEquals("/tickets", request.path.substringBefore('?'))
            val fields = fields(request)
            assertEquals("post", fields["ticket[qtype]"])
            assertEquals("42", fields["ticket[disp_id]"])
            assertEquals("Retained report draft", fields["ticket[reason]"])
            assertEquals("1", fields["ticket[report_reason]"])
        }
    }

    @Test fun failedFlagRetainsParentAndExactTarget() = withReport(ReportTarget("post", 73, deletionFlag = true)) { model, requests, failWrite ->
        compose.onNodeWithText("Reason: Choose a reason").performScrollTo().performClick()
        compose.onNodeWithText("Inferior or duplicate").performScrollTo().performClick()
        compose.onNode(hasSetTextAction()).performScrollTo().performClick().performTextInput("99")
        holdForVisualCheck()
        compose.onNodeWithText("Submit flag").assertIsDisplayed().performClick()
        compose.waitUntil(10_000) { model.state.value.error != null && !model.state.value.saving }
        compose.runOnIdle { assertEquals("inferior", model.state.value.flag); assertEquals("99", model.state.value.parent); assertFalse(model.state.value.saved) }
        compose.onNode(hasSetTextAction()).performScrollTo().assertTextContains("99")
        compose.onNodeWithText("Reason: Inferior or duplicate").performScrollTo().assertIsDisplayed()
        assertEquals(1, requests.count { it.method == "POST" })
        failWrite.set(false)
        compose.onNodeWithText("Submit flag").performClick()
        compose.waitUntil(10_000) { model.state.value.saved && !model.state.value.saving }
        val writes = requests.filter { it.method == "POST" }
        assertEquals(2, writes.size)
        writes.forEach { request ->
            assertEquals("/post_flags.json", request.path.substringBefore('?'))
            val fields = fields(request)
            assertEquals("73", fields["post_flag[post_id]"])
            assertEquals("inferior", fields["post_flag[reason_name]"])
            assertEquals("99", fields["post_flag[parent_id]"])
        }
    }

    @Test fun failedImagePreviewStillAllowsExactTargetReport() = withReport(ReportTarget("post", 42), brokenPreview = true) { model, requests, failWrite ->
        compose.waitUntil(10_000) { compose.onAllNodesWithText("Media unavailable").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Media unavailable").assertIsDisplayed()
        compose.onNodeWithContentDescription("Post #42").assertDoesNotExist()
        assertTrue(requests.any { it.path == "/preview/42.jpg" })
        compose.onNodeWithText("Category: Choose a reason").performScrollTo().performClick()
        compose.onNodeWithText("Tags").performClick()
        compose.onNode(hasSetTextAction()).performScrollTo().performClick().performTextInput("Report with unavailable image")
        failWrite.set(false)
        compose.onNodeWithText("Report", substring = false).assertIsEnabled().performClick()
        compose.waitUntil(10_000) { model.state.value.saved && !model.state.value.saving }
        val request = requests.single { it.method == "POST" }
        assertEquals("/tickets", request.path.substringBefore('?'))
        val fields = fields(request)
        assertEquals("post", fields["ticket[qtype]"])
        assertEquals("42", fields["ticket[disp_id]"])
        assertEquals("Report with unavailable image", fields["ticket[reason]"])
        assertEquals("1", fields["ticket[report_reason]"])
    }

    private fun fields(request: ProbeRequest): Map<String, String> =
        (request.path.substringAfter('?', "") + "&" + request.body.toString(Charsets.UTF_8)).split('&').filter { '=' in it }.associate {
            URLDecoder.decode(it.substringBefore('='), "UTF-8") to URLDecoder.decode(it.substringAfter('='), "UTF-8")
        }

    private fun assertLoadedPreview(id: Long) {
        compose.waitUntil(10_000) { compose.onAllNodesWithContentDescription("Post #$id").fetchSemanticsNodes().isNotEmpty() }
        val image = compose.onNodeWithContentDescription("Post #$id")
        image.assertIsDisplayed()
        // The fixture is a color-bar JPEG. These pixels prove decoded content reached
        // the actual image node, rather than only observing a request or placeholder.
        compose.waitUntil(10_000) {
            val pixels = image.captureToImage().toPixelMap()
            var red = 0; var green = 0; var blue = 0
            for (y in 0 until pixels.height step 8) for (x in 0 until pixels.width step 8) {
                val pixel = pixels[x, y]
                if (pixel.red > .8f && pixel.green < .2f && pixel.blue < .2f) red++
                if (pixel.green > .8f && pixel.red < .2f && pixel.blue < .2f) green++
                if (pixel.blue > .8f && pixel.red < .2f && pixel.green < .2f) blue++
            }
            red > 10 && green > 10 && blue > 10
        }
        holdForVisualCheck()
    }

    private fun holdForVisualCheck() {
        if (InstrumentationRegistry.getArguments().getString("reportPreviewVisual") == "true") {
            compose.waitForIdle()
            val until = android.os.SystemClock.uptimeMillis() + 15_000
            // Keep Compose frames running while external screenshot/gesture tools
            // inspect the form. Normal assertions never depend on this dwell.
            compose.waitUntil(20_000) { android.os.SystemClock.uptimeMillis() >= until }
        }
    }
}
