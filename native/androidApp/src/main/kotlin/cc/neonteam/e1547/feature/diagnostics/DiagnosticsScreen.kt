package cc.neonteam.e1547.feature.diagnostics

import android.text.format.Formatter
import androidx.compose.ui.platform.LocalContext
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import cc.neonteam.e1547.core.resources.appPluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.selection.allAvailableSelected
import cc.neonteam.e1547.core.selection.toggleAvailableSelection
import cc.neonteam.e1547.core.logs.DiagnosticEntry
import cc.neonteam.e1547.core.logs.DiagnosticFile
import cc.neonteam.e1547.core.logs.DiagnosticLevel
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable fun DiagnosticsScreen(modifier: Modifier = Modifier) {
    val activity = LocalActivity.current as ComponentActivity
    val model: DiagnosticsViewModel = viewModel(factory = activity.defaultViewModelProviderFactory)
    val state by model.state.collectAsStateWithLifecycle()
    val list = rememberLazyListState()
    var files by rememberSaveable { mutableStateOf(false) }
    var filters by rememberSaveable { mutableStateOf(false) }
    var expanded by remember { mutableStateOf(setOf<Long>()) }
    val export = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/x-ndjson"), model::export)
    val clipboardLabel = stringResource(R.string.diagnostics_title)
    BackHandler(state.selected.isNotEmpty()) { model.clearSelection() }
    LaunchedEffect(list, model) {
        snapshotFlow { Triple(list.firstVisibleItemIndex, list.firstVisibleItemScrollOffset, list.isScrollInProgress) }
            .collect { (index, offset, scrolling) -> if (scrolling) model.position(index == 0 && offset <= 4) }
    }
    LaunchedEffect(state.entries.firstOrNull()?.id, state.scrollRevision, state.file?.name) {
        if (state.following && state.entries.isNotEmpty() && !list.isScrollInProgress) list.scrollToItem(0)
    }
    LaunchedEffect(state.file?.name) { expanded = emptySet() }
    Column(modifier.fillMaxSize()) {
        FlowRow(Modifier.fillMaxWidth().padding(horizontal = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            TextButton(onClick = { files = true; model.loadFiles() }) { Text(stringResource(R.string.diagnostics_saved)) }
            TextButton(onClick = { filters = true }) { Text(stringResource(R.string.diagnostics_levels)) }
            TextButton(onClick = model::toggleSelectAll, enabled = state.entries.isNotEmpty()) {
                Text(stringResource(if (allAvailableSelected(state.entries.map { it.id }, state.selected)) R.string.action_deselect_all else R.string.diagnostics_select_all))
            }
            if (state.file != null) TextButton(onClick = { model.source(null) }) { Text(stringResource(R.string.diagnostics_live)) }
        }
        OutlinedTextField(value = state.query, onValueChange = model::query, label = { Text(stringResource(R.string.diagnostics_search)) },
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp), singleLine = true)
        FlowRow(Modifier.padding(horizontal = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (state.selected.isNotEmpty()) TextButton(onClick = model::clearSelection) { Text(stringResource(R.string.diagnostics_clear_selection, state.selected.size)) }
            TextButton(onClick = { model.copy(clipboardLabel) }, enabled = state.entries.isNotEmpty() && !state.working) {
                Text(stringResource(if (state.selected.isEmpty()) R.string.diagnostics_copy_visible else R.string.diagnostics_copy_selected))
            }
            TextButton(onClick = { model.prepareExport(); export.launch("e1547-logs.jsonl") }, enabled = state.entries.isNotEmpty() && !state.working) {
                Text(stringResource(if (state.selected.isEmpty()) R.string.diagnostics_export_visible else R.string.diagnostics_export_selected))
            }
        }
        if (state.persistenceFailed) Text(stringResource(R.string.diagnostics_persistence_failed), Modifier.padding(16.dp), color = MaterialTheme.colorScheme.error)
        if (state.loading || state.working) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (!state.loading && state.entries.isEmpty()) Text(stringResource(R.string.diagnostics_empty), Modifier.padding(24.dp))
        LazyColumn(Modifier.weight(1f).fillMaxWidth(), state = list, reverseLayout = true) {
            items(state.entries, key = { it.id }) { entry ->
                DiagnosticRow(entry, entry.id in state.selected, entry.id in expanded,
                    onClick = { if (state.selected.isNotEmpty()) model.select(entry.id) else expanded = if (entry.id in expanded) expanded - entry.id else expanded + entry.id },
                    onSelect = { model.select(entry.id) })
            }
            if (state.hasEarlier) item(key = "earlier") {
                TextButton(onClick = model::earlier, enabled = !state.loadingEarlier, modifier = Modifier.fillMaxWidth()) {
                    Text(stringResource(if (state.loadingEarlier) R.string.diagnostics_loading_earlier else R.string.diagnostics_load_earlier))
                }
            }
        }
        if (!state.following) FilledTonalButton(onClick = model::newest, modifier = Modifier.fillMaxWidth().padding(16.dp)) {
            Text(stringResource(if (state.newEntries) R.string.diagnostics_new_entries else R.string.diagnostics_newest))
        }
    }
    if (filters) ModalBottomSheet(onDismissRequest = { filters = false }) {
        Text(stringResource(R.string.diagnostics_levels), Modifier.padding(16.dp), style = MaterialTheme.typography.titleLarge)
        DiagnosticLevel.entries.filter { state.file != null || it >= state.recording }.forEach { level ->
            ListItem(content = { Text(stringResource(level.labelResource())) }, trailingContent = {
                Checkbox(level in state.levels, { model.level(level, it) })
            }, modifier = Modifier.combinedClickable(onClick = { model.level(level, level !in state.levels) }))
        }
        if (state.file == null) ListItem(content = { Text(stringResource(R.string.diagnostics_verbose)) }, supportingContent = {
            Text(stringResource(R.string.diagnostics_recording, stringResource(state.recording.labelResource())))
        }, trailingContent = { Switch(state.verbose, model::verbose) })
        Spacer(Modifier.height(16.dp))
    }
    if (files) DiagnosticFilesSheet(state.files, state.working, onDismiss = { files = false }, onOpen = { model.source(it); files = false }, onDelete = model::delete)
    if (state.failed) AlertDialog(onDismissRequest = model::clearError, title = { Text(stringResource(R.string.diagnostics_failed)) },
        confirmButton = { TextButton(onClick = model::clearError) { Text(stringResource(R.string.diagnostics_ok)) } })
}

@Composable private fun DiagnosticRow(entry: DiagnosticEntry, checked: Boolean, expanded: Boolean, onClick: () -> Unit, onSelect: () -> Unit) {
    Column(Modifier.fillMaxWidth().combinedClickable(onClick = onClick, onLongClick = onSelect).semantics { selected = checked }) {
        ListItem(content = { Text(entry.message, maxLines = if (expanded) Int.MAX_VALUE else 3) }, supportingContent = {
            Text("${entry.level.name} · ${displayTime(entry.time)} · ${entry.source}", style = MaterialTheme.typography.labelSmall)
        }, trailingContent = { if (checked) Checkbox(true, { onSelect() }) })
        if (expanded) SelectionContainer { Text(entry.text(), Modifier.padding(horizontal = 16.dp, vertical = 8.dp), style = MaterialTheme.typography.bodySmall) }
        HorizontalDivider()
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable private fun DiagnosticFilesSheet(files: List<DiagnosticFile>, working: Boolean, onDismiss: () -> Unit,
                                           onOpen: (DiagnosticFile?) -> Unit, onDelete: (List<DiagnosticFile>) -> Unit) {
    var selected by remember { mutableStateOf(setOf<String>()) }
    var confirmation by remember { mutableStateOf<List<DiagnosticFile>?>(null) }
    LaunchedEffect(files) { selected = selected.intersect(files.map { it.name }.toSet()) }
    BackHandler(selected.isNotEmpty()) { selected = emptySet() }
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.fillMaxHeight(0.85f)) {
            Text(stringResource(R.string.diagnostics_saved), Modifier.padding(16.dp), style = MaterialTheme.typography.titleLarge)
            if (working) LinearProgressIndicator(Modifier.fillMaxWidth())
            FlowRow(Modifier.padding(horizontal = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                TextButton(onClick = { onOpen(null) }) { Text(stringResource(R.string.diagnostics_live)) }
                TextButton(onClick = { selected = toggleAvailableSelection(files.map { it.name }, selected) }, enabled = files.isNotEmpty()) {
                    Text(stringResource(if (allAvailableSelected(files.map { it.name }, selected)) R.string.action_deselect_all else R.string.diagnostics_select_all))
                }
                if (selected.isNotEmpty()) {
                    TextButton(onClick = { selected = emptySet() }) { Text(stringResource(R.string.action_cancel)) }
                    TextButton(onClick = { confirmation = files.filter { it.name in selected } }, enabled = !working) {
                        Text(stringResource(R.string.diagnostics_delete_selected, selected.size))
                    }
                }
            }
            LazyColumn(Modifier.weight(1f)) {
                if (files.isEmpty() && !working) item { Text(stringResource(R.string.diagnostics_files_empty), Modifier.padding(24.dp)) }
                items(files, key = { it.name }) { file ->
                    fun toggle() { selected = if (file.name in selected) selected - file.name else selected + file.name }
                    ListItem(content = { Text(displayTime(file.createdAt)) }, supportingContent = {
                        val size = Formatter.formatFileSize(LocalContext.current, file.bytes)
                        Text(if (file.current) stringResource(R.string.diagnostics_file_current, size) else size)
                    }, leadingContent = { Checkbox(file.name in selected, { toggle() }) }, trailingContent = {
                        TextButton(onClick = { confirmation = listOf(file) }, enabled = !working) { Text(stringResource(R.string.diagnostics_delete)) }
                    }, modifier = Modifier.combinedClickable(onClick = { if (selected.isEmpty()) onOpen(file) else toggle() }, onLongClick = { toggle() }))
                }
            }
        }
    }
    confirmation?.let { confirmed ->
        AlertDialog(onDismissRequest = { confirmation = null }, title = {
            Text(appPluralStringResource(R.plurals.diagnostics_delete_confirmation, confirmed.size, confirmed.size))
        }, text = { Text(stringResource(R.string.diagnostics_delete_message)) }, confirmButton = {
            TextButton(onClick = { confirmation = null; onDelete(confirmed) }) { Text(stringResource(R.string.diagnostics_delete)) }
        }, dismissButton = { TextButton(onClick = { confirmation = null }) { Text(stringResource(R.string.action_cancel)) } })
    }
}

private fun displayTime(value: Long): String = DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
    .withZone(ZoneId.systemDefault()).format(Instant.ofEpochMilli(value))

@Composable fun DiagnosticsSettings(onOpenLogs: () -> Unit, modifier: Modifier = Modifier) {
    val activity = LocalActivity.current as ComponentActivity
    val model: SupportSettingsViewModel = viewModel(factory = activity.defaultViewModelProviderFactory)
    val settings by model.settings.collectAsStateWithLifecycle()
    val failed by model.failed.collectAsStateWithLifecycle()
    Column(modifier) {
        Text(stringResource(R.string.diagnostics_title), Modifier.padding(16.dp), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
        ListItem(content = { Text(stringResource(R.string.diagnostics_open)) }, modifier = Modifier.combinedClickable(onClick = onOpenLogs))
        ListItem(content = { Text(stringResource(R.string.diagnostics_verbose)) }, trailingContent = { Switch(settings.verboseLogs, model::verbose) })
        if (settings.developerMode) ListItem(content = { Text(stringResource(R.string.diagnostics_developer)) }, trailingContent = { Switch(true, model::developer) })
        if (failed) Text(stringResource(R.string.diagnostics_preferences_failed), Modifier.padding(16.dp), color = MaterialTheme.colorScheme.error)
    }
}

private fun DiagnosticLevel.labelResource() = when (this) {
    DiagnosticLevel.TRACE -> R.string.diagnostics_level_trace
    DiagnosticLevel.DEBUG -> R.string.diagnostics_level_debug
    DiagnosticLevel.INFO -> R.string.diagnostics_level_info
    DiagnosticLevel.WARN -> R.string.diagnostics_level_warn
    DiagnosticLevel.ERROR -> R.string.diagnostics_level_error
}
