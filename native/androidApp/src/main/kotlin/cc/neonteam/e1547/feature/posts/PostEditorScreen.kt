package cc.neonteam.e1547.feature.posts

import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import cc.neonteam.e1547.R
import cc.neonteam.e1547.feature.markup.DTextEditor
import cc.neonteam.e1547.ui.navigation.ErrorNotice

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun PostEditorScreen(identityId: String, postId: Long, onDone: () -> Unit, onOpenLink: (String) -> Unit, onChallenge: () -> Unit) {
    val activity = LocalActivity.current as ComponentActivity
    val model: PostEditorViewModel = viewModel(key = "$identityId:edit:$postId", factory = activity.defaultViewModelProviderFactory)
    LaunchedEffect(model) { model.initialize(postId) }
    val state by model.state.collectAsStateWithLifecycle()
    LaunchedEffect(state.saved) { if (state.saved) onDone() }
    if (state.base == null) {
        Column(Modifier.fillMaxSize()) {
            state.error?.let { ErrorNotice(it, model::load, onChallenge) }
            if (state.loading) LinearProgressIndicator(Modifier.fillMaxWidth())
        }
        return
    }
    val draft = state.draft
    val description = rememberTextFieldState(draft.description)
    val tags = rememberTextFieldState(draft.tags)
    val parent = rememberTextFieldState(draft.parent)
    val sources = rememberTextFieldState(draft.sources)
    val reason = rememberTextFieldState(draft.reason)
    fun capture() = model.update { it.copy(description = description.text.toString(), tags = tags.text.toString(),
        parent = parent.text.toString(), sources = sources.text.toString(), reason = reason.text.toString()) }
    // Persist the draft without echoing delayed Flow snapshots into the native input buffer.
    LaunchedEffect(description, tags, parent, sources, reason) {
        snapshotFlow { listOf(description.text.toString(), tags.text.toString(), parent.text.toString(), sources.text.toString(), reason.text.toString()) }
            .collect { capture() }
    }
    fun submit() { capture(); model.save() }
    Column(Modifier.fillMaxSize()) {
        state.error?.let { ErrorNotice(it, ::submit, onChallenge) }
        if (state.loading) LinearProgressIndicator(Modifier.fillMaxWidth())
        LazyColumn(Modifier.weight(1f).testTag("post_editor_fields"), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            item {
                Text(stringResource(R.string.posts_description), style = MaterialTheme.typography.titleMedium)
                DTextEditor(description, onOpenLink, Modifier.fillMaxWidth(), enabled = !state.saving)
            }
            item { PostTagEditor(tags, !state.saving, model, onChallenge) }
            item {
                Text(stringResource(R.string.posts_rating), style = MaterialTheme.typography.labelLarge)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf("s" to R.string.posts_safe, "q" to R.string.posts_questionable, "e" to R.string.posts_explicit).forEach { (value, label) ->
                        FilterChip(draft.rating == value, { model.update { it.copy(rating = value) } }, enabled = !state.saving, label = { Text(stringResource(label)) })
                    }
                }
            }
            item { OutlinedTextField(state = parent, enabled = !state.saving,
                label = { Text(stringResource(R.string.post_edit_parent)) }, lineLimits = TextFieldLineLimits.SingleLine, isError = !draft.validParent,
                supportingText = { Text(stringResource(if (draft.validParent) R.string.post_edit_parent_hint else R.string.post_edit_parent_invalid)) }, modifier = Modifier.fillMaxWidth()) }
            item { OutlinedTextField(state = sources, enabled = !state.saving,
                label = { Text(stringResource(R.string.posts_sources)) }, modifier = Modifier.fillMaxWidth(), lineLimits = TextFieldLineLimits.MultiLine(minHeightInLines = 2)) }
            item { OutlinedTextField(state = reason, enabled = !state.saving,
                label = { Text(stringResource(R.string.post_edit_reason)) }, modifier = Modifier.fillMaxWidth()) }
        }
        Surface {
            Row(Modifier.fillMaxWidth().imePadding().padding(horizontal = 20.dp, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedButton(onClick = onDone, enabled = !state.saving, modifier = Modifier.weight(1f).heightIn(min = 56.dp)) { Text(stringResource(R.string.action_cancel), style = MaterialTheme.typography.titleMedium) }
                Button(onClick = ::submit, enabled = state.base != null && !state.saving && draft.validParent,
                    modifier = Modifier.weight(1f).heightIn(min = 56.dp)) {
                    if (state.saving) CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
                    else Text(stringResource(R.string.action_save), style = MaterialTheme.typography.titleMedium)
                }
            }
        }
    }
}
