package cc.neonteam.e1547.feature.tasks

import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.clickable
import androidx.compose.ui.Alignment
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.text.style.TextOverflow
import cc.neonteam.e1547.ui.navigation.AppIcon
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import cc.neonteam.e1547.core.resources.appPluralStringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.files.MediaExporter
import cc.neonteam.e1547.core.selection.allAvailableSelected
import cc.neonteam.e1547.core.selection.toggleAvailableSelection
import kotlinx.coroutines.delay

@Composable
private fun tasksModel(): TasksViewModel {
    val activity = LocalActivity.current as ComponentActivity
    return viewModel(viewModelStoreOwner = activity, key = "tasks", factory = activity.defaultViewModelProviderFactory)
}

/** A single Activity-owned picker; workers never launch permission UI. */
@Composable
fun TaskFolderHost(enabled: Boolean = true, canPresent: () -> Boolean = { true }) {
    val model = tasksModel()
    val request by model.repository.folderRequest.collectAsStateWithLifecycle()
    var launched by rememberSaveable { mutableStateOf(false) }
    val latestRequest by rememberUpdatedState(request)
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        // Keep the launch claimed until the asynchronous grant/DB update clears the request.
        latestRequest?.let { model.repository.folderResult(it, uri) }
    }
    LaunchedEffect(request, enabled) {
        if (request == null) launched = false
        else if (enabled && canPresent() && !launched) { launched = true; picker.launch(MediaExporter.INITIAL_DIRECTORY) }
    }
}

@Composable
fun TaskProgress(identityId: String?, onOpen: () -> Unit, modifier: Modifier = Modifier) {
    val model = tasksModel()
    val allRecords by model.records.collectAsStateWithLifecycle()
    val records = allRecords.filter { it.identityId == identityId }
    var batch by remember { mutableStateOf<String?>(null) }
    var visible by remember { mutableStateOf(false) }
    val running = records.firstOrNull { it.active }
    LaunchedEffect(running?.batchId) { if (running != null) { batch = running.batchId; visible = true } }
    val selected = records.filter { it.batchId == batch }
    LaunchedEffect(selected.any { it.active }, batch) {
        if (batch != null && selected.none { it.active }) { delay(2_000); visible = false }
    }
    if (visible && selected.isNotEmpty()) {
        val progress = selected.sumOf { if (!it.active) 1.0 else if (it.bytesTotal > 0) (it.bytesDone.toDouble() / it.bytesTotal).coerceIn(0.0, 1.0) else 0.0 }.toFloat() / selected.size
        Surface(modifier.clickable(onClick = onOpen), color = MaterialTheme.colorScheme.secondaryContainer) {
            Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                Text(appPluralStringResource(R.plurals.tasks_progress, selected.size, selected.count { !it.active }, selected.size), style = MaterialTheme.typography.labelLarge)
                LinearProgressIndicator(progress = { progress.coerceIn(0f, 1f) }, modifier = Modifier.fillMaxWidth().padding(top = 6.dp))
            }
        }
    }
}

@Composable
fun TasksScreen(identityId: String?, onOpenPost: (Long) -> Unit, onChallenge: () -> Unit, onCredentials: () -> Unit, modifier: Modifier = Modifier) {
    val model = tasksModel()
    val allRecords by model.records.collectAsStateWithLifecycle()
    val records = allRecords.filter { it.identityId == identityId }
    val busy by model.busy.collectAsStateWithLifecycle()
    val error by model.error.collectAsStateWithLifecycle()
    val session by model.session.collectAsStateWithLifecycle()
    val rules by model.rules.collectAsStateWithLifecycle()
    var selection by rememberSaveable(identityId) { mutableStateOf(emptyList<Long>()) }
    fun toggle(id: Long) { selection = if (id in selection) selection - id else selection + id }
    BackHandler(selection.isNotEmpty()) { selection = emptyList() }
    cc.neonteam.e1547.ui.navigation.SelectionBackHandler(selection.isNotEmpty(), { selection.isNotEmpty() }) { selection = emptyList() }
    LaunchedEffect(records.map { it.id }) { selection = selection.filter { id -> records.any { it.id == id } } }
    fun group(task: TaskRecord) = if (task.active) 0 else if (task.status in setOf(TaskStatus.FAILED, TaskStatus.UNCERTAIN, TaskStatus.PAUSED)) 1 else 2
    val ordered = records.sortedWith(compareBy<TaskRecord> { group(it) }.thenBy { if (it.active) it.createdAt else -it.createdAt }.thenBy { if (it.active) it.id else -it.id })
    Column(modifier.fillMaxSize()) {
        if (selection.isNotEmpty()) Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton({ selection = emptyList() }) { AppIcon(R.drawable.ic_back, stringResource(R.string.tasks_selection_clear)) }
            Text(stringResource(R.string.tasks_selection_count, selection.size), modifier = Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
            TextButton({ selection = toggleAvailableSelection(records.map { it.id }, selection).toList() }, enabled = records.isNotEmpty()) {
                Text(stringResource(if (allAvailableSelected(records.map { it.id }, selection)) R.string.action_deselect_all else R.string.tasks_select_all))
            }
        }
        LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(vertical = 8.dp)) {
            item {
                Row(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    OutlinedButton(model::cancelAll, enabled = records.any { it.active && it.status != TaskStatus.PUBLISHING }, modifier = Modifier.weight(1f).heightIn(min = 48.dp)) { Text(stringResource(R.string.tasks_cancel_all)) }
                    OutlinedButton(model::clearDone, enabled = records.any { it.status in setOf(TaskStatus.COMPLETED, TaskStatus.CANCELED) }, modifier = Modifier.weight(1f).heightIn(min = 48.dp)) { Text(stringResource(R.string.tasks_clear_done)) }
                }
            }
            item { DownloadDirectorySetting(allowForget = false) }
            error?.let { item { Column(Modifier.padding(16.dp)) {
                Text(stringResource(it.resource()), color = MaterialTheme.colorScheme.error)
                if (it == TaskError.CHALLENGE) TextButton(onChallenge) { Text(stringResource(R.string.action_verify)) }
                if (it == TaskError.AUTHENTICATION) TextButton(onCredentials) { Text(stringResource(R.string.account_sign_in)) }
            } } }
            if (records.isEmpty()) item { Text(stringResource(R.string.tasks_empty), Modifier.padding(24.dp), style = MaterialTheme.typography.bodyLarge) }
            ordered.groupBy(::group).forEach { (section, rows) ->
                item(key = "group:$section") { Text(stringResource(when (section) { 0 -> R.string.tasks_active_group; 1 -> R.string.tasks_attention_group; else -> R.string.tasks_done_group }),
                    Modifier.padding(horizontal = 16.dp, vertical = 12.dp), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary) }
                items(rows, key = { it.id }) { task ->
                    var menu by remember { mutableStateOf(false) }
                    ListItem(content = { Text(stringResource(R.string.tasks_action_post, stringResource(task.action.resource()), task.postId), maxLines = 2, overflow = TextOverflow.Ellipsis) },
                        leadingContent = { TaskThumbnail(task, session, rules) },
                        supportingContent = { Column {
                            if (task.action == TaskAction.DOWNLOAD) task.fileName?.let { Text(it, maxLines = 1, overflow = TextOverflow.Ellipsis) }
                            Text(stringResource(R.string.tasks_status_time, stringResource(task.status.resource()), android.text.format.DateUtils.getRelativeTimeSpanString(task.completedAt ?: task.createdAt).toString()), style = MaterialTheme.typography.bodySmall)
                            if (task.status == TaskStatus.RUNNING) {
                                if (task.bytesTotal > 0) LinearProgressIndicator(progress = { (task.bytesDone.toFloat() / task.bytesTotal).coerceIn(0f, 1f) }, modifier = Modifier.fillMaxWidth())
                                else LinearProgressIndicator(Modifier.fillMaxWidth())
                            }
                            if (task.status == TaskStatus.CANCELED && task.remoteApplied == true) Text(stringResource(R.string.tasks_remote_completed), style = MaterialTheme.typography.bodySmall)
                            task.error?.let { Text(stringResource(it.resource()), color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
                        } },
                        trailingContent = {
                            if (selection.isNotEmpty()) Checkbox(task.id in selection, { toggle(task.id) })
                            else Box {
                                IconButton({ menu = true }, enabled = task.id !in busy) { AppIcon(R.drawable.ic_more, stringResource(R.string.tasks_actions)) }
                                DropdownMenu(menu, { menu = false }) {
                                    fun action(block: () -> Unit) { menu = false; block() }
                                    when {
                                        task.status == TaskStatus.PUBLISHING -> Unit
                                        task.active -> DropdownMenuItem(text = { Text(stringResource(R.string.action_cancel)) }, onClick = { action { model.cancel(task.id) } })
                                        task.needsReconciliation -> DropdownMenuItem(text = { Text(stringResource(R.string.tasks_check_result)) }, onClick = { action { model.reconcile(task.id) } })
                                        task.status in setOf(TaskStatus.FAILED, TaskStatus.CANCELED, TaskStatus.PAUSED) -> DropdownMenuItem(text = { Text(stringResource(R.string.action_retry)) }, onClick = { action { model.retry(task.id) } })
                                    }
                                    if (task.error == TaskError.CHALLENGE) DropdownMenuItem(text = { Text(stringResource(R.string.action_verify)) }, onClick = { action(onChallenge) })
                                    if (task.error == TaskError.AUTHENTICATION) DropdownMenuItem(text = { Text(stringResource(R.string.account_sign_in)) }, onClick = { action(onCredentials) })
                                    if (task.status == TaskStatus.WAITING_FOLDER || task.error in setOf(TaskError.FOLDER_REQUIRED, TaskError.PERMISSION, TaskError.UNSUPPORTED_PROVIDER)) DropdownMenuItem(text = { Text(stringResource(R.string.tasks_choose_folder)) }, onClick = { action(model::chooseDirectory) })
                                    if (!task.active) DropdownMenuItem(text = { Text(stringResource(R.string.tasks_dismiss)) }, onClick = { action { model.dismiss(task.id) } })
                                    DropdownMenuItem(text = { Text(stringResource(R.string.tasks_select_task)) }, onClick = { action { toggle(task.id) } })
                                }
                            }
                        }, colors = ListItemDefaults.colors(containerColor = if (task.id in selection) MaterialTheme.colorScheme.secondaryContainer else MaterialTheme.colorScheme.surface),
                        modifier = Modifier.animateItem().semantics { selected = task.id in selection }.combinedClickable(onClick = { if (selection.isNotEmpty()) toggle(task.id) else onOpenPost(task.postId) }, onLongClick = { toggle(task.id) }, onLongClickLabel = stringResource(R.string.tasks_select_task)))
                }
            }
        }
        if (selection.isNotEmpty() && identityId != null) {
            val snapshot = records.filter { it.id in selection }
            val actions = buildList {
                if (snapshot.any { it.active && it.status != TaskStatus.PUBLISHING }) add("cancel" to R.string.action_cancel)
                if (snapshot.any { !it.needsReconciliation && it.status in setOf(TaskStatus.FAILED, TaskStatus.CANCELED, TaskStatus.PAUSED) }) add("retry" to R.string.action_retry)
                if (snapshot.any { it.needsReconciliation }) add("check" to R.string.tasks_check_result)
                if (snapshot.any { !it.active }) add("dismiss" to R.string.tasks_dismiss)
            }
            Surface(color = MaterialTheme.colorScheme.surfaceContainer) {
                Column(Modifier.padding(horizontal = 20.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    actions.chunked(2).forEach { row -> Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        row.forEach { (operation, label) -> FilledTonalButton({ model.bulk(identityId, snapshot, operation); selection = emptyList() }, modifier = Modifier.weight(1f).heightIn(min = 56.dp)) { Text(stringResource(label)) } }
                    } }
                }
            }
        }
    }
}

@Composable
fun DownloadDirectorySetting(modifier: Modifier = Modifier, allowForget: Boolean = true) {
    val model = tasksModel()
    val directory by model.directory.collectAsStateWithLifecycle()
    val directoryName by model.directoryName.collectAsStateWithLifecycle()
    Column(modifier) {
        ListItem(content = { Text(stringResource(R.string.tasks_folder)) }, supportingContent = {
            Text(if (directory == null) stringResource(R.string.tasks_folder_not_selected) else directoryName ?: stringResource(R.string.tasks_folder_selected))
        }, modifier = Modifier.clickable(onClick = model::chooseDirectory))
        if (allowForget && directory != null) TextButton(model::forgetDirectory) { Text(stringResource(R.string.tasks_forget_folder)) }
    }
}

private fun TaskAction.resource() = when (this) { TaskAction.DOWNLOAD -> R.string.tasks_download; TaskAction.FAVORITE -> R.string.tasks_favorite; TaskAction.UNFAVORITE -> R.string.tasks_unfavorite }
private fun TaskStatus.resource() = when (this) {
    TaskStatus.PENDING -> R.string.tasks_pending; TaskStatus.RUNNING -> R.string.tasks_running; TaskStatus.PUBLISHING -> R.string.tasks_saving
    TaskStatus.WAITING_FOLDER -> R.string.tasks_folder_not_selected; TaskStatus.COMPLETED -> R.string.tasks_completed; TaskStatus.FAILED -> R.string.tasks_failed
    TaskStatus.CANCELED -> R.string.tasks_canceled; TaskStatus.UNCERTAIN -> R.string.tasks_uncertain; TaskStatus.PAUSED -> R.string.tasks_paused
}
fun TaskError.resource() = when (this) {
    TaskError.NETWORK -> R.string.tasks_error_network; TaskError.AUTHENTICATION -> R.string.tasks_error_auth
    TaskError.CHALLENGE -> R.string.tasks_error_challenge; TaskError.FORBIDDEN -> R.string.tasks_error_forbidden
    TaskError.NOT_FOUND -> R.string.tasks_error_not_found; TaskError.RATE_LIMITED -> R.string.tasks_error_rate_limit
    TaskError.SERVER -> R.string.tasks_error_server; TaskError.INVALID_RESPONSE -> R.string.tasks_error_response
    TaskError.INVALID_FILE -> R.string.tasks_error_file; TaskError.FOLDER_REQUIRED -> R.string.tasks_error_folder
    TaskError.PERMISSION -> R.string.tasks_error_permission; TaskError.STORAGE -> R.string.tasks_error_storage
    TaskError.OWNER_CHANGED -> R.string.tasks_error_owner; TaskError.INTERRUPTED -> R.string.tasks_error_interrupted
    TaskError.UNKNOWN_RESULT -> R.string.tasks_error_unknown; TaskError.UNSUPPORTED_PROVIDER -> R.string.tasks_error_provider
}
