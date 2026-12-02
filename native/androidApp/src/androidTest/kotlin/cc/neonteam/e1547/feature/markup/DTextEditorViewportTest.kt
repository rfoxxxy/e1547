package cc.neonteam.e1547.feature.markup

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.text.TextRange
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.ui.unit.dp
import androidx.test.espresso.Espresso.closeSoftKeyboard
import cc.neonteam.e1547.probe.MediaProbeActivity
import cc.neonteam.e1547.theme.E1547Theme
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.abs
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

/** The editor is a real lazy form item, as in PostEditorScreen. */
class DTextEditorViewportTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun longUnicodeDraftScrollsInsideBoundedEditorAndKeepsLowerActionsReachable() {
        val selected = "Начало 🧪 日本語 e\u0301"
        val original = selected + "\n" + (1..1_000).joinToString("\n") {
            "$it — Привет мир • 日本語の文章 • Ελληνικά • العربية • 🦊🧪 • e\u0301"
        } + "\nКонец 終わり 🦊"
        val draft = TextFieldState(original, TextRange(0, selected.length))
        val saved = AtomicReference<Pair<String, TextRange>>()
        var outerPosition: () -> Pair<Int, Int> = { error("Form not composed") }
        compose.runOnUiThread {
            compose.activity.setContent {
                E1547Theme {
                    val list = rememberLazyListState()
                    SideEffect { outerPosition = { list.firstVisibleItemIndex to list.firstVisibleItemScrollOffset } }
                    Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
                        LazyColumn(Modifier.weight(1f), state = list, contentPadding = PaddingValues(16.dp)) {
                            item { DTextEditor(draft, {}) }
                            item { Text("Following form controls", Modifier.padding(vertical = 16.dp)) }
                        }
                        Button(onClick = { saved.set(draft.text.toString() to draft.selection) }, modifier = Modifier.fillMaxWidth().imePadding().padding(16.dp)) {
                            Text("Save draft")
                        }
                    }
                }
            }
        }
        val field = compose.onNode(hasSetTextAction())
        field.assertHeightIsEqualTo(360.dp)
        compose.onNodeWithText("Bold").assertIsDisplayed()
        compose.onNodeWithText("Save draft").assertIsDisplayed()
        val initialOuterPosition = compose.runOnIdle { outerPosition() }
        // Observe actual rendered text inside the field, excluding its outline,
        // label and initial selection, while also checking the parent position.
        val beforeScroll = field.captureToImage().toPixelMap()
        field.performTouchInput { swipeUp(durationMillis = 400) }
        compose.waitForIdle()
        val afterScroll = field.captureToImage().toPixelMap()
        assertEquals(beforeScroll.width, afterScroll.width)
        assertEquals(beforeScroll.height, afterScroll.height)
        var changedPixels = 0
        var sampledPixels = 0
        for (y in beforeScroll.height / 4 until beforeScroll.height * 4 / 5 step 2) {
            for (x in beforeScroll.width / 10 until beforeScroll.width * 9 / 10 step 2) {
                val before = beforeScroll[x, y]
                val after = afterScroll[x, y]
                if (abs(before.red - after.red) + abs(before.green - after.green) + abs(before.blue - after.blue) > .12f) changedPixels++
                sampledPixels++
            }
        }
        assertTrue("A native swipe must move visible text inside the fixed field ($changedPixels/$sampledPixels changed pixels)",
            changedPixels > sampledPixels * .02)
        compose.runOnIdle {
            assertEquals("The field must consume the swipe before the parent form", initialOuterPosition, outerPosition())
            assertEquals(original, draft.text.toString())
            assertEquals(TextRange(0, selected.length), draft.selection)
        }
        compose.onNodeWithText("Bold").performClick()
        val formatted = "[b]$selected[/b]" + original.substring(selected.length)
        compose.runOnIdle { assertEquals(formatted, draft.text.toString()) }
        field.performTextInputSelection(TextRange(formatted.length))
        val ending = "\nAdded at end: 尾 🧪 e\u0301"
        field.performTextInput(ending)
        closeSoftKeyboard()
        compose.waitForIdle()
        compose.runOnIdle {
            assertEquals(formatted + ending, draft.text.toString())
            assertEquals(TextRange((formatted + ending).length), draft.selection)
        }
        field.assertHeightIsEqualTo(360.dp)
        compose.onNodeWithText("Save draft").assertIsDisplayed().performClick()
        compose.runOnIdle { assertEquals(draft.text.toString() to draft.selection, saved.get()) }
    }
}
