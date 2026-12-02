package cc.neonteam.e1547.posts

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsProperties
import java.util.concurrent.CompletableFuture
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.lifecycle.SavedStateHandle
import androidx.test.platform.app.InstrumentationRegistry
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.identity.IdentitySecrets
import cc.neonteam.e1547.core.storage.IdentitySummary
import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.probe.LoopbackServer
import cc.neonteam.e1547.probe.MediaProbeActivity
import cc.neonteam.e1547.probe.ProbeResponse
import cc.neonteam.e1547.theme.E1547Theme
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class PostEditorInputTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()
    private fun hardwareInput(text: String) {
        val injection = CompletableFuture.runAsync { InstrumentationRegistry.getInstrumentation().sendStringSync(text) }
        // Hardware events run continuously while the Compose test clock renders frames,
        // as it does in the ordinary app. Do not pause rendering for the entire burst.
        compose.waitUntil(10_000) { injection.isDone }
        injection.get()
    }
    @Test fun rapidHardwareKeysKeepDescriptionTagsAndCaretInOrder() {
        LoopbackServer { request ->
            ProbeResponse(if (request.path.startsWith("/tags/")) "[]".toByteArray() else
                """{"post":{"id":42,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":null,"width":640,"height":480},"preview":{"jpg":null}},"tags":{"general":["old_tag"]},"description":"","rating":"s","stats":{"score":{"total":20},"fav_count":0},"uploader_id":1,"pools":[],"flags":{"deleted":false}}}""".toByteArray())
        }.use { server ->
            val sessions = ApiSessionProvider()
            val repository = PostsRepository()
            var mutations: PostMutations? = null
            lateinit var model: PostEditorViewModel
            try {
                compose.runOnUiThread {
                    sessions.replace(IdentitySummary("fixture", server.baseUrl, "reader", 0), IdentitySecrets(apiKey = "test-key"))
                    val coordinator = PostMutations(sessions, repository).also { mutations = it }
                    model = PostEditorViewModel(sessions, repository, coordinator, SavedStateHandle())
                    compose.activity.viewModelStore.put("fixture:edit:42", model)
                    compose.activity.setContent { E1547Theme {
                        Box(Modifier.fillMaxSize().safeDrawingPadding()) { PostEditorScreen("fixture", 42, {}, {}, {}) }
                    } }
                }
                compose.waitUntil(10_000) { compose.onAllNodesWithText("Message text").fetchSemanticsNodes().isNotEmpty() }
                compose.onNodeWithText("Message text").performClick()
                compose.waitForIdle()
                compose.onNodeWithText("Message text").assertIsFocused()
                val sentence = "Native Android fixture edit."
                // Key events arrive continuously, without waiting for Compose idle between characters.
                hardwareInput(sentence)
                compose.waitForIdle()
                val fieldText = compose.onNodeWithText("Message text").fetchSemanticsNode().config[SemanticsProperties.EditableText].text
                compose.runOnIdle { assertEquals("field=<$fieldText>", sentence, model.state.value.draft.description) }
                hardwareInput("!")
                compose.runOnIdle { assertEquals("$sentence!", model.state.value.draft.description) }
                compose.onNodeWithTag("post_editor_fields").performScrollToNode(hasText("old_tag"))
                compose.onNodeWithText("old_tag").performClick().performTextClearance()
                compose.waitForIdle()
                hardwareInput("cat dog fox")
                compose.waitForIdle()
                compose.runOnIdle { assertEquals("cat dog fox", model.state.value.draft.tags) }
                hardwareInput("!")
                compose.runOnIdle { assertEquals("cat dog fox!", model.state.value.draft.tags) }
            } finally {
                compose.runOnUiThread { compose.activity.viewModelStore.clear(); mutations?.close(); sessions.invalidate() }
            }
        }
    }
}
