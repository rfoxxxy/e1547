package cc.neonteam.e1547.feature.history

import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.clickable
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.paging.LoadState
import androidx.paging.compose.collectAsLazyPagingItems
import androidx.paging.compose.itemKey
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.selection.allAvailableSelected
import cc.neonteam.e1547.core.selection.toggleAvailableSelection
import cc.neonteam.e1547.feature.community.shareText
import cc.neonteam.e1547.feature.markup.DTextView
import cc.neonteam.e1547.feature.posts.PostDText
import cc.neonteam.e1547.ui.navigation.AppIcon
import cc.neonteam.e1547.ui.navigation.LocalPresentationGate
import cc.neonteam.e1547.ui.navigation.SelectionBackHandler
import kotlinx.coroutines.delay
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun HistoryScreen(identityId: String, onOpenLink: (String) -> Unit) {
    val activity = LocalActivity.current as ComponentActivity
    val model: HistoryViewModel = viewModel(key = "$identityId:history", factory = activity.defaultViewModelProviderFactory)
    LaunchedEffect(model) { model.initialize(identityId) }
    val rows = model.rows.collectAsLazyPagingItems()
    val prefs by model.preferences.collectAsStateWithLifecycle()
    val activeSession by model.sessions.session.collectAsStateWithLifecycle()
    val session = activeSession?.takeIf { it.identity.id == identityId }
    val error by model.error.collectAsStateWithLifecycle()
    val description by model.description.collectAsStateWithLifecycle()
    val query = rememberTextFieldState()
    val linkQuery = rememberTextFieldState()
    val titleQuery = rememberTextFieldState()
    val descriptionQuery = rememberTextFieldState()
    var categories by rememberSaveable { mutableStateOf(listOf("ITEMS", "SEARCHES")) }
    var types by rememberSaveable { mutableStateOf(listOf("POSTS", "POOLS", "TOPICS", "USERS", "WIKIS")) }
    var selectedDate by rememberSaveable { mutableStateOf<Long?>(null) }
    var datePicker by rememberSaveable { mutableStateOf(false) }
    var filters by rememberSaveable { mutableStateOf(false) }
    var settings by rememberSaveable { mutableStateOf(false) }
    var clear by rememberSaveable { mutableStateOf(false) }
    var confirmTrim by rememberSaveable { mutableStateOf(false) }
    var selected by remember(identityId) { mutableStateOf(setOf<Long>()) }
    val context = LocalContext.current
    val gate = LocalPresentationGate.current
    val loaded = rows.itemSnapshotList.items
    LaunchedEffect(loaded) { selected = selected.intersect(loaded.map { it.id }.toSet()) }
    BackHandler(selected.isNotEmpty()) { selected = emptySet() }
    SelectionBackHandler(true, { selected.isNotEmpty() }, { selected = emptySet() })
    val search = query.text.toString()
    val day = selectedDate?.let { Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate() }
    val criteria = HistoryFilter(search, linkQuery.text.toString(), titleQuery.text.toString(), descriptionQuery.text.toString(), categories, types, day)
    LaunchedEffect(criteria) {
        selected = emptySet()
        delay(200)
        model.filter(criteria)
    }
    Column {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(state = query, label = { Text(stringResource(R.string.history_search)) }, modifier = Modifier.weight(1f))
            IconButton(onClick = { filters = !filters }) { AppIcon(R.drawable.ic_filter, stringResource(R.string.history_filters)) }
            Box {
                var menu by remember { mutableStateOf(false) }
                IconButton(onClick = { menu = true }) { AppIcon(R.drawable.ic_more, stringResource(R.string.history_actions)) }
                DropdownMenu(menu, { menu = false }) {
                    DropdownMenuItem(text = { Text(stringResource(R.string.nav_settings)) }, onClick = { menu = false; settings = true })
                    DropdownMenuItem(text = { Text(stringResource(if (allAvailableSelected(loaded.map { it.id }, selected)) R.string.action_deselect_all else R.string.history_select_all)) },
                        enabled = loaded.isNotEmpty(), onClick = { menu = false; selected = toggleAvailableSelection(loaded.map { it.id }, selected) })
                    DropdownMenuItem(text = { Text(stringResource(R.string.history_clear)) }, onClick = { menu = false; clear = true })
                }
            }
        }
        androidx.compose.animation.AnimatedVisibility(filters) {
            Column(Modifier.heightIn(max = 400.dp).verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(state = linkQuery, label = { Text(stringResource(R.string.history_filter_link)) }, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(state = titleQuery, label = { Text(stringResource(R.string.history_filter_title)) }, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(state = descriptionQuery, label = { Text(stringResource(R.string.history_filter_description)) }, modifier = Modifier.fillMaxWidth())
                Text(stringResource(R.string.history_category), style = MaterialTheme.typography.labelLarge)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf("ITEMS" to R.string.history_items, "SEARCHES" to R.string.history_searches).forEach { (key, title) ->
                        FilterChip(key in categories, { categories = if (key in categories) categories - key else categories + key }, label = { Text(stringResource(title)) })
                    }
                }
                Text(stringResource(R.string.history_type), style = MaterialTheme.typography.labelLarge)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf("POSTS" to R.string.nav_post, "POOLS" to R.string.nav_pools, "TOPICS" to R.string.nav_forum,
                        "USERS" to R.string.user_title, "WIKIS" to R.string.wiki_title).forEach { (key, title) ->
                        FilterChip(key in types, { types = if (key in types) types - key else types + key }, label = { Text(stringResource(title)) })
                    }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = { datePicker = true }) { Text(day?.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM)) ?: stringResource(R.string.history_date)) }
                    if (day != null) TextButton(onClick = { selectedDate = null }) { Text(stringResource(R.string.history_all_dates)) }
                }
            }
        }
        if (error) Text(stringResource(R.string.error_storage), Modifier.padding(16.dp), color = MaterialTheme.colorScheme.error)
        LazyColumn(Modifier.weight(1f)) {
            if (rows.loadState.refresh is LoadState.Loading) item { LinearProgressIndicator(Modifier.fillMaxWidth()) }
            if (rows.loadState.refresh is LoadState.Error) item { HistoryLoadError(rows::retry) }
            if (rows.itemCount == 0 && rows.loadState.refresh is LoadState.NotLoading) item { Text(stringResource(R.string.history_empty), Modifier.padding(24.dp)) }
            items(rows.itemCount, key = rows.itemKey { it.id }) { index -> rows[index]?.let { row ->
                ListItem(content = { Text(historyTitle(row)) },
                    supportingContent = { Column {
                        Text(Instant.ofEpochMilli(row.visitedAt).atZone(ZoneId.systemDefault()).format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)), style = MaterialTheme.typography.labelSmall)
                        row.subtitlePreview?.takeIf(String::isNotBlank)?.let { Text(it, maxLines = 2, style = MaterialTheme.typography.bodySmall) }
                    } }, leadingContent = { if (selected.isNotEmpty()) Checkbox(row.id in selected, onCheckedChange = { selected = if (row.id in selected) selected - row.id else selected + row.id })
                        else HistoryThumbnail(row, session, prefs?.blacklist?.lines()) },
                    trailingContent = { var menu by remember { mutableStateOf(false) }; Box {
                        IconButton(onClick = { menu = true }) { AppIcon(R.drawable.ic_more, stringResource(R.string.history_actions)) }
                        DropdownMenu(menu, { menu = false }) {
                            if (row.hasDescription) DropdownMenuItem(text = { Text(stringResource(R.string.history_description)) }, onClick = { menu = false; model.showDescription(row.id) })
                            DropdownMenuItem(text = { Text(stringResource(R.string.community_share)) }, onClick = { menu = false; shareText(context, row.link) })
                            DropdownMenuItem(text = { Text(stringResource(R.string.action_remove)) }, onClick = { menu = false; model.delete(listOf(row.id)) })
                        }
                    } }, modifier = Modifier.combinedClickable(onClick = {
                        if (selected.isNotEmpty()) selected = if (row.id in selected) selected - row.id else selected + row.id else onOpenLink(row.link)
                    }, onLongClick = { selected = if (row.id in selected) selected - row.id else selected + row.id }))
            } }
            if (rows.loadState.append is LoadState.Loading) item { Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() } }
            if (rows.loadState.append is LoadState.Error) item { HistoryLoadError(rows::retry) }
        }
        if (selected.isNotEmpty()) Row(Modifier.fillMaxWidth().padding(16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick = { selected = emptySet() }, modifier = Modifier.weight(1f).heightIn(min = 56.dp)) { Text(stringResource(R.string.action_cancel)) }
            Button(onClick = { model.delete(selected.toList()); selected = emptySet() }, modifier = Modifier.weight(1f).heightIn(min = 56.dp)) {
                Text(stringResource(R.string.history_delete_selected, selected.size))
            }
        }
    }
    if (gate.allowed) description?.let { state ->
        HistoryDescriptionDialog(state, session, prefs?.blacklist?.lines(), onRetry = { model.showDescription(state.id) }, onClose = model::dismissDescription,
            onOpenLink = { if (gate.isAllowed()) { model.dismissDescription(); onOpenLink(it) } })
    }
    if (datePicker) {
        val state = rememberDatePickerState(initialSelectedDateMillis = selectedDate)
        DatePickerDialog(onDismissRequest = { datePicker = false }, confirmButton = { TextButton(onClick = { selectedDate = state.selectedDateMillis; datePicker = false }) { Text(stringResource(R.string.action_done)) } },
            dismissButton = { TextButton(onClick = { datePicker = false }) { Text(stringResource(R.string.action_cancel)) } }) { DatePicker(state) }
    }
    if (clear) AlertDialog(onDismissRequest = { clear = false }, title = { Text(stringResource(R.string.history_clear)) }, text = { Text(stringResource(R.string.history_clear_message)) },
        confirmButton = { TextButton(onClick = { model.clear(); clear = false }) { Text(stringResource(R.string.action_remove), color = MaterialTheme.colorScheme.error) } },
        dismissButton = { TextButton(onClick = { clear = false }) { Text(stringResource(R.string.action_cancel)) } })
    if (settings) AlertDialog(onDismissRequest = { settings = false }, title = { Text(stringResource(R.string.nav_history)) }, text = {
        Column {
            ListItem(content = { Text(stringResource(R.string.history_record)) }, trailingContent = { Switch(prefs?.writeHistory != false, { model.settings(it, prefs?.trimHistory == true) }) })
            ListItem(content = { Text(stringResource(R.string.history_trim)) }, trailingContent = { Switch(prefs?.trimHistory == true, { if (it) confirmTrim = true else model.settings(prefs?.writeHistory != false, false) }) })
        }
    }, confirmButton = { TextButton(onClick = { settings = false }) { Text(stringResource(R.string.action_done)) } })
    if (confirmTrim) AlertDialog(onDismissRequest = { confirmTrim = false }, title = { Text(stringResource(R.string.history_trim)) },
        text = { Text(stringResource(R.string.history_trim_confirm)) },
        confirmButton = { TextButton(onClick = { model.settings(prefs?.writeHistory != false, true); confirmTrim = false }) { Text(stringResource(R.string.action_done)) } },
        dismissButton = { TextButton(onClick = { confirmTrim = false }) { Text(stringResource(R.string.action_cancel)) } })

}

@Composable
private fun historyTitle(row: cc.neonteam.e1547.core.storage.HistorySummary): String {
    row.title?.takeIf(String::isNotBlank)?.let { return it.replace('_', ' ') }
    val uri = android.net.Uri.parse(row.link)
    if (row.category == "SEARCHES") return when (row.type) {
        "POSTS" -> uri.getQueryParameter("tags")?.takeIf(String::isNotBlank) ?: stringResource(R.string.history_all_posts)
        "POOLS" -> uri.getQueryParameter("search[name_matches]")?.takeIf(String::isNotBlank) ?: stringResource(R.string.nav_pools)
        "TOPICS" -> uri.getQueryParameter("search[title_matches]")?.takeIf(String::isNotBlank) ?: stringResource(R.string.nav_forum)
        else -> uri.getQueryParameter("search[title]")?.takeIf(String::isNotBlank) ?: stringResource(R.string.wiki_title)
    }
    val id = uri.lastPathSegment?.toLongOrNull()
    if (row.type == "POSTS" && id != null) return stringResource(R.string.posts_post_title, id)
    return uri.lastPathSegment?.takeIf(String::isNotBlank) ?: row.link
}

@Composable
private fun HistoryLoadError(retry: () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(16.dp)) {
        Text(stringResource(R.string.error_storage), color = MaterialTheme.colorScheme.error)
        OutlinedButton(onClick = retry, modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp)) { Text(stringResource(R.string.action_retry)) }
    }
}

@Composable
internal fun HistoryDescriptionDialog(state: HistoryDescriptionState, session: cc.neonteam.e1547.core.api.NativeSession?, rules: List<String>?,
    onRetry: () -> Unit, onClose: () -> Unit, onOpenLink: (String) -> Unit) {
    val windowHeight = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.height.toDp() }
    Dialog(onDismissRequest = onClose) {
        Surface(shape = MaterialTheme.shapes.extraLarge) {
            Column(Modifier.fillMaxWidth().heightIn(max = windowHeight * 0.9f).padding(20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                val entry = state.entry
                Text(entry?.title?.takeIf(String::isNotBlank)?.replace('_', ' ') ?: stringResource(R.string.history_description),
                    style = MaterialTheme.typography.titleLarge, maxLines = 3,
                    modifier = if (entry != null) Modifier.clickable { onOpenLink(entry.link) } else Modifier)
                Box(Modifier.weight(1f, fill = false).fillMaxWidth().verticalScroll(rememberScrollState())) {
                    when {
                        state.loading -> CircularProgressIndicator(Modifier.align(Alignment.Center))
                        state.failed -> HistoryLoadError(onRetry)
                        entry == null -> Text(stringResource(R.string.history_description_unavailable))
                        entry.subtitle.isNullOrEmpty() -> Text(stringResource(R.string.history_description_empty))
                        session != null -> PostDText(entry.subtitle, session, rules, onOpenLink)
                        else -> DTextView(entry.subtitle, onOpenLink)
                    }
                }
                OutlinedButton(onClick = onClose, modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp)) { Text(stringResource(R.string.action_close)) }
            }
        }
    }
}
