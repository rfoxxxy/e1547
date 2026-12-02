package cc.neonteam.e1547.feature.markup

import android.content.ClipboardManager
import android.content.ClipData
import androidx.compose.ui.input.key.Key
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.probe.MediaProbeActivity
import cc.neonteam.e1547.theme.E1547Theme
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

/** Touches the actual reader/editor; parser-only assertions do not close these paths. */
class DTextInteractionTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun styledTextLinksUseNativeInteractions() {
        val opened = AtomicReference<String>()
        show { DTextView("[b]bold[/b] [i]italic[/i] \"link\":/posts/42", opened::set) }
        awaitText("bold italic link")
        val text = compose.onNodeWithText("bold italic link").fetchSemanticsNode().config[SemanticsProperties.Text].single()
        assertTrue(text.spanStyles.any { it.item.fontWeight == FontWeight.Bold })
        assertTrue(text.spanStyles.any { it.item.fontStyle == FontStyle.Italic })
        clickText("bold italic link", "link")
        compose.runOnIdle { assertEquals("/posts/42", opened.get()) }
    }

    @Test fun styledSelectionCopiesThroughNativeShortcut() {
        show { DTextView("[b]bold[/b] [i]italic[/i] \"link\":/posts/42", {}) }
        awaitText("bold italic link")
        val clipboard = compose.activity.getSystemService(ClipboardManager::class.java)
        compose.runOnIdle { clipboard.setPrimaryClip(ClipData.newPlainText("test", "before-copy")) }
        val node = compose.onNodeWithText("bold italic link")
        val result = layout("bold italic link")
        node.performTouchInput { longClick(result.getBoundingBox(1).center) }
        // Real native input, not a call into the reader or a clipboard mock.
        // API37's remote floating toolbar is visible in captured screenshots,
        // but is not exposed in this runner's view/accessibility window trees.
        node.performKeyInput { keyDown(Key.CtrlLeft); pressKey(Key.C); keyUp(Key.CtrlLeft) }
        compose.waitUntil(5_000) { clipboard.primaryClip?.getItemAt(0)?.text?.toString() == "bold" }
        compose.runOnIdle { assertEquals("bold", clipboard.primaryClip?.getItemAt(0)?.text?.toString()) }
    }

    @Test fun spoilerSectionAndThumbnailSlotsRespectVisibilityAndCallerPolicy() {
        val received = mutableSetOf<String>()
        show {
            DTextView("thumb #41 [spoiler]thumb #43[/spoiler]\n\n[section=Details]Section body[/section]\n\n[spoiler]Block body[/spoiler]", {},
                thumbnailContent = { reference ->
                    SideEffect { received.add(reference.id) }
                    // A real caller resolves policy before image loading. This
                    // injected caller deliberately withholds reference 43.
                    Text(if (reference.id == "43") "Policy hidden" else "Media ${reference.id}")
                })
        }
        awaitText("Media 41")
        compose.onNodeWithText("Section body").assertDoesNotExist()
        compose.onNodeWithText("Details").assert(SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.StateDescription, "Collapsed"))
        compose.onNodeWithText("Block body").assertDoesNotExist()
        compose.runOnIdle { assertEquals(setOf("41"), received) }
        clickText("post #41 Show spoiler", "Show spoiler")
        awaitText("Policy hidden")
        compose.runOnIdle { assertEquals(setOf("41", "43"), received) }
        compose.onNodeWithText("Media 43").assertDoesNotExist()
        clickText("post #41 post #43", "post #43")
        awaitText("post #41 Show spoiler")
        compose.onNodeWithText("Policy hidden").assertDoesNotExist()
        compose.onNodeWithText("Details").performClick()
        compose.onNodeWithText("Section body").assertIsDisplayed()
        compose.onNodeWithText("Details").assert(SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.StateDescription, "Expanded"))
        compose.onNodeWithText("Details").performClick()
        compose.onNodeWithText("Section body").assertDoesNotExist()
        compose.onNodeWithText("Spoiler").performClick()
        compose.onNodeWithText("Block body").assertIsDisplayed()
    }

    @Test fun anchorOpensItsClosedAncestorAndScrollsToTarget() {
        val opened = AtomicReference<String>()
        val text = "[[#inside|Jump]]\n\n" + (1..24).joinToString("\n\n") { "Paragraph $it" } +
            "\n\n[section=Far section][#inside]Destination[/section]"
        show { DTextView(text, opened::set) }
        awaitText("Jump")
        compose.onNodeWithText("Destination").assertDoesNotExist()
        clickText("Jump", "Jump")
        awaitText("Destination")
        compose.onNodeWithText("Destination").assertIsDisplayed()
        compose.runOnIdle { assertNull("An internal anchor must not leave the reader", opened.get()) }
    }

    @Test fun editorFormattingPreviewAndLinkInsertionKeepTheDraft() {
        val draft = TextFieldState("Keep chosen end", TextRange(5, 11))
        val opened = AtomicReference<String>()
        show { DTextEditor(draft, opened::set) }
        compose.onNodeWithText("Bold").performClick()
        compose.runOnIdle { assertEquals("Keep [b]chosen[/b] end", draft.text.toString()) }
        compose.onNodeWithText("Preview").performClick()
        awaitText("Keep chosen end")
        compose.runOnIdle { assertEquals("Keep [b]chosen[/b] end", draft.text.toString()) }
        compose.onNodeWithText("Write").performClick()
        compose.onNode(hasSetTextAction()).performTextInputSelection(TextRange(draft.text.length))
        compose.onNodeWithText("Link").performScrollTo().performClick()
        compose.onNode(hasSetTextAction() and hasText("URL")).performTextInput("https://example.test/page")
        compose.onNodeWithText("Insert").performClick()
        val expected = "Keep [b]chosen[/b] end\"https://example.test/page\":[https://example.test/page]"
        compose.runOnIdle { assertEquals(expected, draft.text.toString()) }
        compose.onNodeWithText("Preview").performClick()
        awaitText("Keep chosen endhttps://example.test/page")
        clickText("Keep chosen endhttps://example.test/page", "https://example.test/page")
        compose.runOnIdle { assertEquals("https://example.test/page", opened.get()); assertEquals(expected, draft.text.toString()) }
    }

    private fun show(content: @Composable () -> Unit) {
        compose.runOnUiThread {
            compose.activity.setContent {
                E1547Theme {
                    Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).verticalScroll(rememberScrollState()).padding(16.dp)) { content() }
                }
            }
        }
    }
    private fun awaitText(text: String) {
        compose.waitUntil(10_000) { compose.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty() }
    }
    private fun layout(text: String): TextLayoutResult {
        val results = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText(text).performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(results) }
        return results.single()
    }
    private fun clickText(text: String, target: String) {
        val result = layout(text)
        val offset = text.indexOf(target)
        require(offset >= 0)
        compose.onNodeWithText(text).performTouchInput { click(result.getBoundingBox(offset + target.length / 2).center) }
    }
}
