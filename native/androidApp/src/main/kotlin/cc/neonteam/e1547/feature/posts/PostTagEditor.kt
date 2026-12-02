package cc.neonteam.e1547.feature.posts

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cc.neonteam.e1547.R
import cc.neonteam.e1547.feature.tags.TagCategory
import cc.neonteam.e1547.feature.tags.TagCategoryStripe
import cc.neonteam.e1547.feature.tags.tagCategoryName
import cc.neonteam.e1547.ui.navigation.ErrorNotice

@Composable
fun PostTagEditor(input: TextFieldState, enabled: Boolean, model: PostEditorViewModel, onChallenge: () -> Unit) {
    val value = input.text.toString()
    var preview by rememberSaveable { mutableStateOf(false) }
    val tags by model.tags.collectAsStateWithLifecycle()
    val suggestions by model.suggestions.collectAsStateWithLifecycle()
    val session by model.sessions.session.collectAsStateWithLifecycle()
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val requester = remember { FocusRequester() }
    LaunchedEffect(input, preview) {
        if (!preview) snapshotFlow { input.text.toString() to input.selection.end }.collect { (text, caret) -> model.autocomplete(text, caret) }
    }
    LaunchedEffect(preview, value, session?.generation) { if (preview) model.previewTags() }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(stringResource(R.string.posts_tags), style = MaterialTheme.typography.titleMedium)
            TextButton(enabled = enabled, onClick = {
                model.update { it.copy(tags = input.text.toString()) }
                preview = !preview
                if (preview) { focus.clearFocus(); keyboard?.hide(); model.autocomplete("", 0) }
            }) { Text(stringResource(if (preview) R.string.action_edit else R.string.tags_preview)) }
        }
        if (preview) {
            if (tags.loading) LinearProgressIndicator(Modifier.fillMaxWidth())
            tags.error?.let { ErrorNotice(it, model::previewTags, onChallenge) }
            tags.tags.forEach { tag ->
                ListItem(leadingContent = { TagCategoryStripe(TagCategory.byId(tag.category)) }, content = { Text(tag.name) }, supportingContent = {
                    Column {
                        tag.resolved?.takeIf { it != tag.name }?.let { Text(stringResource(R.string.tags_resolves_to, it)) }
                        if (tag.implies.isNotEmpty()) Text(stringResource(R.string.tags_implies, tag.implies.joinToString(", ")))
                        Text(stringResource(R.string.tags_category, tagCategoryName(tag.category)))
                    }
                }, trailingContent = { tag.postCount?.let { Text(it.toString()) } })
            }
        } else {
            OutlinedTextField(state = input, enabled = enabled,
                modifier = Modifier.fillMaxWidth().focusRequester(requester), lineLimits = TextFieldLineLimits.MultiLine(minHeightInLines = 3, maxHeightInLines = 6))
            if (suggestions.isNotEmpty()) LazyColumn(Modifier.fillMaxWidth().heightIn(max = 200.dp)) {
                items(suggestions, key = { it.id }) { tag ->
                    ListItem(leadingContent = { TagCategoryStripe(TagCategory.byId(tag.category)) }, content = { Text(tag.name) }, trailingContent = { Text(tag.count.toString()) }, modifier = Modifier.clickable {
                        val replacement = SearchCompletion.replace(input.text.toString(), input.selection.end, tag.name)
                        input.edit { replace(0, length, replacement.first); selection = TextRange(replacement.second) }
                        model.update { it.copy(tags = input.text.toString()) }; model.autocomplete("", 0); requester.requestFocus()
                    })
                }
            }
        }
    }
}
