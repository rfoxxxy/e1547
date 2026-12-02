package cc.neonteam.e1547.feature.posts

import androidx.compose.foundation.layout.*
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.R
import cc.neonteam.e1547.feature.blacklist.NumberRange
import cc.neonteam.e1547.ui.navigation.AppIcon

/** The raw field and the structured controls edit exactly the same draft. */
@Composable
fun SearchFilters(query: String, onApply: (String) -> Unit) {
    var draft by remember(query) { mutableStateOf(query) }
    var expanded by remember { mutableStateOf(true) }
    val requester = remember { FocusRequester() }
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    Column(Modifier.fillMaxWidth().navigationBarsPadding().imePadding()) {
        OutlinedTextField(draft, { draft = it }, label = { Text(stringResource(R.string.browse_search_hint)) },
            leadingIcon = { IconButton(onClick = {
                expanded = !expanded
                if (expanded) { focus.clearFocus(); keyboard?.hide() } else { requester.requestFocus(); keyboard?.show() }
            }) { FilterDisclosureIcon(expanded) } },
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp).focusRequester(requester))
        if (expanded) StructuredFilters(draft, { draft = it }, Modifier.weight(1f, fill = false))
        Button(onClick = { keyboard?.hide(); onApply(draft) }, modifier = Modifier.fillMaxWidth().padding(16.dp).heightIn(min = 56.dp)) {
            Text(stringResource(R.string.posts_apply_filters), style = MaterialTheme.typography.titleMedium)
        }
    }
}

@Composable
fun StructuredFilters(query: String, onChange: (String) -> Unit, modifier: Modifier = Modifier) {
    val expression = remember(query) { SearchExpression.parse(query) }
    fun update(name: String, value: String?) { onChange(expression.set(name, value).toString()) }
    Column(modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        NumberRangeControl(R.string.posts_minimum_score, expression["score"]) { update("score", it) }
        NumberRangeControl(R.string.posts_minimum_favorites, expression["favcount"]) { update("favcount", it) }
        FilterChoice(R.string.posts_sort, expression["order"], listOf(null to R.string.posts_default, "new" to R.string.posts_newest,
            "score" to R.string.posts_score, "favcount" to R.string.posts_favorite_count, "rank" to R.string.posts_rank, "random" to R.string.posts_random)) { update("order", it) }
        FilterChoice(R.string.posts_rating, expression["rating"], listOf(null to R.string.posts_all, "s" to R.string.posts_safe,
            "q" to R.string.posts_questionable, "e" to R.string.posts_explicit)) { update("rating", it) }
        listOf("inpool" to R.string.posts_has_pool, "ischild" to R.string.posts_is_child, "isparent" to R.string.posts_is_parent).forEach { (key, label) ->
            FilterChoice(label, expression[key], listOf(null to R.string.posts_any, "true" to R.string.posts_yes, "false" to R.string.posts_no)) { update(key, it) }
        }
        FilterChoice(R.string.posts_upload_date, expression["date"], listOf(null to R.string.posts_all, "day" to R.string.posts_last_day,
            "week" to R.string.posts_last_week, "month" to R.string.posts_last_month, "year" to R.string.posts_last_year)) { update("date", it) }
        FilterChoice(R.string.posts_status, expression["status"], listOf(null to R.string.posts_default, "active" to R.string.posts_active,
            "pending" to R.string.posts_pending, "deleted" to R.string.posts_deleted, "flagged" to R.string.posts_flagged, "any" to R.string.posts_any)) { update("status", it) }
    }
}

@Composable
private fun NumberRangeControl(label: Int, value: String?, onChange: (String?) -> Unit) {
    var open by remember { mutableStateOf(false) }
    OutlinedButton(onClick = { open = true }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
        Text(stringResource(label), Modifier.weight(1f))
        Text(value ?: stringResource(R.string.posts_any))
    }
    if (open) NumberRangeDialog(label, value, onClose = { open = false }, onSave = { onChange(it); open = false })
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun NumberRangeDialog(title: Int, value: String?, onClose: () -> Unit, onSave: (String?) -> Unit) {
    var draft by remember(value) { mutableStateOf(value ?: ">=20") }
    var mode by remember { mutableIntStateOf(when { ".." in draft -> 3; draft.startsWith('<') || draft.startsWith("=<") -> 1; draft.startsWith('>') || draft.startsWith("=>") -> 2; else -> 0 }) }
    val labels = listOf(R.string.range_exact, R.string.range_at_most, R.string.range_at_least, R.string.range_between)
    val canonical = NumberRange.canonical(draft)
    AlertDialog(onDismissRequest = onClose, title = { Text(stringResource(title)) }, text = {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                labels.forEachIndexed { index, label -> FilterChip(selected = mode == index, onClick = {
                    val numbers = Regex("-?\\d+").findAll(draft).map { it.value }.toList()
                    val first = numbers.firstOrNull() ?: "20"
                    val end = numbers.getOrNull(1) ?: "100"
                    mode = index
                    draft = when (index) { 0 -> first; 1 -> "<=$first"; 2 -> ">=$first"; else -> "$first..$end" }
                }, label = { Text(stringResource(label)) }) }
            }
            OutlinedTextField(draft, { draft = it }, label = { Text(stringResource(R.string.range_value)) }, singleLine = true,
                isError = draft.isNotBlank() && canonical == null, supportingText = {
                    if (draft.isNotBlank() && canonical == null) Text(stringResource(R.string.range_invalid))
                })
            TextButton(onClick = { onSave(null) }) { Text(stringResource(R.string.action_clear)) }
        }
    }, confirmButton = {
        Button(enabled = canonical != null || draft.isBlank(), onClick = { onSave(canonical) }, modifier = Modifier.heightIn(min = 56.dp)) { Text(stringResource(R.string.action_save)) }
    }, dismissButton = { OutlinedButton(onClick = onClose, modifier = Modifier.heightIn(min = 56.dp)) { Text(stringResource(R.string.action_cancel)) } })
}

@Composable
fun FilterChoice(label: Int, current: String?, choices: List<Pair<String?, Int>>, onSelect: (String?) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        OutlinedButton(onClick = { expanded = true }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
            Text(stringResource(label), Modifier.weight(1f))
            Text(stringResource(choices.firstOrNull { it.first == current }?.second ?: choices.first().second))
        }
        DropdownMenu(expanded, { expanded = false }) {
            choices.forEach { (value, text) -> DropdownMenuItem(text = { Text(stringResource(text)) }, onClick = { onSelect(value); expanded = false }) }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun FilterDisclosureIcon(expanded: Boolean) {
    val angle by animateFloatAsState(if (expanded) 180f else 0f, MaterialTheme.motionScheme.defaultSpatialSpec(), label = "filter_disclosure")
    AppIcon(R.drawable.ic_expand, stringResource(if (expanded) R.string.search_collapse_filters else R.string.search_expand_filters), Modifier.graphicsLayer { rotationZ = angle })
}
