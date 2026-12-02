package cc.neonteam.e1547.feature.markup

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.unit.dp
import androidx.test.espresso.Espresso.closeSoftKeyboard
import androidx.test.platform.app.InstrumentationRegistry
import cc.neonteam.e1547.R
import cc.neonteam.e1547.probe.MediaProbeActivity
import cc.neonteam.e1547.theme.E1547Theme
import java.util.concurrent.CompletableFuture
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

/** Regression for lost hardware keys in a bounded editor inside a lazy form. */
class DTextEditorInputTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun continuousHardwareInputUnicodeAndFormattingRetainExactDraft() {
        val keyEvents = mutableListOf<String>()
        lateinit var state: TextFieldState
        compose.runOnUiThread {
            compose.activity.setContent {
                E1547Theme {
                    Box(Modifier.fillMaxSize().safeDrawingPadding().onPreviewKeyEvent {
                        val event = it.nativeKeyEvent
                        keyEvents += "${event.eventTime}:${event.action}/${event.keyCode}/${event.unicodeChar}/repeat=${event.repeatCount}"
                        false
                    }) { LocalEditorForm { state = it } }
                }
            }
        }
        val field = compose.onNodeWithText(compose.activity.getString(R.string.markup_draft))
        field.performClick()
        compose.waitForIdle()
        field.assertIsFocused()
        val sentence = "Native Android fixture edit."
        fun assertDraft(expected: String, selection: TextRange = TextRange(expected.length)) {
            compose.waitForIdle()
            val rendered = field.fetchSemanticsNode().config[SemanticsProperties.EditableText].text
            compose.runOnIdle {
                val evidence = "rendered=<$rendered>; keys=${keyEvents.joinToString("; ")}"
                assertEquals(evidence, expected, state.text.toString())
                assertEquals(evidence, expected, rendered)
                assertEquals(evidence, selection, state.selection)
            }
        }
        hardwareInput(sentence)
        assertDraft(sentence)
        hardwareInput("!")
        assertDraft("$sentence!")
        val unicode = "日本語 🧪 e\u0301"
        field.performTextInput(" $unicode")
        val complete = "$sentence! $unicode"
        assertDraft(complete)
        val start = sentence.length + 2
        field.performTextInputSelection(TextRange(complete.length, start))
        closeSoftKeyboard()
        compose.onNodeWithText(compose.activity.getString(R.string.markup_bold)).performScrollTo().performClick()
        assertDraft("$sentence! [b]$unicode[/b]", TextRange(start + 3 + unicode.length))
    }

    private fun hardwareInput(text: String) {
        val injection = CompletableFuture.runAsync {
            InstrumentationRegistry.getInstrumentation().sendStringSync(text)
        }
        compose.waitUntil(10_000) { injection.isDone }
        injection.get()
    }

    @OptIn(ExperimentalLayoutApi::class)
    @Composable
    private fun LocalEditorForm(onAttach: (TextFieldState) -> Unit) {
        val description = rememberTextFieldState()
        val tags = rememberTextFieldState("old_tag")
        var rating by rememberSaveable { mutableStateOf("s") }
        var parent by rememberSaveable { mutableStateOf("") }
        var sources by rememberSaveable { mutableStateOf("") }
        var reason by rememberSaveable { mutableStateOf("") }
        SideEffect { onAttach(description) }
        Column(Modifier.fillMaxSize()) {
            LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                item {
                    Text(stringResource(R.string.posts_description), style = MaterialTheme.typography.titleMedium)
                    DTextEditor(description, {}, Modifier.fillMaxWidth())
                }
                item {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text(stringResource(R.string.posts_tags), style = MaterialTheme.typography.titleMedium)
                            TextButton(onClick = {}) { Text(stringResource(R.string.tags_preview)) }
                        }
                        OutlinedTextField(state = tags, modifier = Modifier.fillMaxWidth(), lineLimits = TextFieldLineLimits.MultiLine(minHeightInLines = 3, maxHeightInLines = 6))
                    }
                }
                item {
                    Text(stringResource(R.string.posts_rating), style = MaterialTheme.typography.labelLarge)
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        listOf("s" to R.string.posts_safe, "q" to R.string.posts_questionable, "e" to R.string.posts_explicit).forEach { (value, label) ->
                            FilterChip(rating == value, { rating = value }, label = { Text(stringResource(label)) })
                        }
                    }
                }
                item { OutlinedTextField(parent, { parent = it }, label = { Text(stringResource(R.string.post_edit_parent)) }, singleLine = true,
                    supportingText = { Text(stringResource(R.string.post_edit_parent_hint)) }, modifier = Modifier.fillMaxWidth()) }
                item { OutlinedTextField(sources, { sources = it }, label = { Text(stringResource(R.string.posts_sources)) }, modifier = Modifier.fillMaxWidth(), minLines = 2) }
                item { OutlinedTextField(reason, { reason = it }, label = { Text(stringResource(R.string.post_edit_reason)) }, modifier = Modifier.fillMaxWidth()) }
            }
            Surface {
                Row(Modifier.fillMaxWidth().imePadding().padding(horizontal = 20.dp, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    OutlinedButton(onClick = {}, modifier = Modifier.weight(1f).heightIn(min = 56.dp)) {
                        Text(stringResource(R.string.action_cancel), style = MaterialTheme.typography.titleMedium)
                    }
                    Button(onClick = {}, modifier = Modifier.weight(1f).heightIn(min = 56.dp)) {
                        Text(stringResource(R.string.action_save), style = MaterialTheme.typography.titleMedium)
                    }
                }
            }
        }
    }

}
