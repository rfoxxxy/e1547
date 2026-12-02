package cc.neonteam.e1547.feature.markup

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.R

/** The caller owns the native input buffer and reads it directly when submitting. */
@Composable
fun DTextEditor(state: TextFieldState, onOpenLink: (String) -> Unit,
                modifier: Modifier = Modifier, enabled: Boolean = true) {
    var preview by rememberSaveable { mutableStateOf(false) }
    var showLink by rememberSaveable { mutableStateOf(false) }
    val url = rememberTextFieldState()
    Column(modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
            SegmentedButton(selected = !preview, onClick = { preview = false }, enabled = enabled, shape = SegmentedButtonDefaults.itemShape(0, 2)) {
                Text(stringResource(R.string.markup_write))
            }
            SegmentedButton(selected = preview, onClick = { preview = true }, enabled = enabled, shape = SegmentedButtonDefaults.itemShape(1, 2)) {
                Text(stringResource(R.string.markup_preview))
            }
        }
        if (preview) {
            Box(Modifier.fillMaxWidth().heightIn(min = 180.dp, max = 360.dp).verticalScroll(rememberScrollState())) {
                if (state.text.isEmpty()) Text(stringResource(R.string.markup_placeholder), color = MaterialTheme.colorScheme.onSurfaceVariant)
                else DTextView(state.text.toString(), onOpenLink)
            }
        } else {
            OutlinedTextField(state = state, enabled = enabled, modifier = Modifier.fillMaxWidth().heightIn(min = 180.dp, max = 360.dp),
                label = { Text(stringResource(R.string.markup_draft)) }, keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences))
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                listOf(R.string.markup_bold to "b", R.string.markup_italic to "i", R.string.markup_underline to "u",
                    R.string.markup_strike to "s", R.string.markup_quote to "quote", R.string.markup_spoiler to "spoiler", R.string.markup_code to "code").forEach { (label, tag) ->
                    TextButton(enabled = enabled, onClick = { DTextEditing.enclose(state, "[$tag]", "[/$tag]") }) { Text(stringResource(label)) }
                }
                TextButton(enabled = enabled, onClick = { showLink = true }) { Text(stringResource(R.string.markup_link)) }
            }
        }
    }
    if (showLink) AlertDialog(onDismissRequest = { showLink = false }, title = { Text(stringResource(R.string.markup_link)) },
        text = { OutlinedTextField(state = url, enabled = enabled, label = { Text(stringResource(R.string.markup_link_url)) }, lineLimits = TextFieldLineLimits.SingleLine,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri)) },
        confirmButton = { TextButton(enabled = enabled && url.text.isNotBlank(), onClick = {
            val target = url.text.toString().trim()
            DTextEditing.enclose(state, "\"", "\":[$target]", target)
            url.edit { replace(0, length, "") }; showLink = false
        }) { Text(stringResource(R.string.markup_insert)) } },
        dismissButton = { TextButton(onClick = { showLink = false }) { Text(stringResource(R.string.markup_cancel)) } })
}

object DTextEditing {
    fun enclose(state: TextFieldState, opening: String, closing: String, emptyText: String = "") {
        state.edit {
            val start = selection.min
            val end = selection.max
            val selected = if (start == end) emptyText else asCharSequence().subSequence(start, end).toString()
            replace(start, end, opening + selected + closing)
            selection = TextRange(start + opening.length + selected.length)
        }
    }
}
