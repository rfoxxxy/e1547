package cc.neonteam.e1547.feature.settings

import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import cc.neonteam.e1547.core.resources.appPluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.ViewModel
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import cc.neonteam.e1547.R
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow

@HiltViewModel
class BackupViewModel @Inject constructor(val service: BackupService, private val sizes: DatabaseSizeService) : ViewModel() {
    val busy = MutableStateFlow(false)
    val preview = MutableStateFlow<BackupPreview?>(null)
    val error = MutableStateFlow<BackupError?>(null)
    val exported = MutableStateFlow(false)
    val databaseSize = sizes.state
    fun measureDatabase() { viewModelScope.launch { sizes.measure() } }
    fun export(uri: Uri) = run { service.export(uri); exported.value = true }
    fun inspect(uri: Uri) = run { preview.value = service.preview(uri) }
    fun cancelPreview() { preview.value = null }
    fun restore() {
        val value = preview.value ?: return
        run {
            try { service.restore(value.backup) } finally { measureDatabase() }
            if (service.state.value.committed || service.state.value.error == null) preview.value = null
        }
    }
    fun recover() = run { try { service.recover() } finally { measureDatabase() } }
    private fun run(block: suspend () -> Unit) {
        if (busy.value) return
        busy.value = true; error.value = null; exported.value = false
        viewModelScope.launch {
            try { block() }
            catch (failure: Exception) { if (failure is CancellationException) throw failure; error.value = (failure as? BackupException)?.kind ?: BackupError.STORAGE }
            finally { busy.value = false }
        }
    }
}

@Composable
fun BackupSettings(modifier: Modifier = Modifier) {
    val activity = LocalActivity.current as ComponentActivity
    val model: BackupViewModel = viewModel(viewModelStoreOwner = activity, key = "backup", factory = activity.defaultViewModelProviderFactory)
    val busy by model.busy.collectAsStateWithLifecycle()
    val error by model.error.collectAsStateWithLifecycle()
    val preview by model.preview.collectAsStateWithLifecycle()
    val exported by model.exported.collectAsStateWithLifecycle()
    val databaseSize by model.databaseSize.collectAsStateWithLifecycle()
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { model.measureDatabase() }
    val create = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { it?.let(model::export) }
    val open = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { it?.let(model::inspect) }
    Column(modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(stringResource(R.string.backup_title), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
        Text(stringResource(R.string.backup_description), style = MaterialTheme.typography.bodyMedium)
        DatabaseSizeRow(databaseSize, model::measureDatabase)
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            OutlinedButton({ create.launch("e1547-android-${System.currentTimeMillis()}.json") }, enabled = !busy, modifier = Modifier.weight(1f).heightIn(min = 56.dp)) { Text(stringResource(R.string.backup_export)) }
            OutlinedButton({ open.launch(arrayOf("application/json", "text/plain", "application/octet-stream")) }, enabled = !busy, modifier = Modifier.weight(1f).heightIn(min = 56.dp)) { Text(stringResource(R.string.backup_import)) }
        }
        if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (exported) Text(stringResource(R.string.backup_exported))
        error?.let { Text(stringResource(it.resource()), color = MaterialTheme.colorScheme.error) }
    }
    preview?.let { value -> AlertDialog(onDismissRequest = { if (!busy) model.cancelPreview() },
        title = { Text(stringResource(R.string.backup_preview)) },
        text = { Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(stringResource(R.string.backup_replace_counts, appPluralStringResource(R.plurals.backup_account_count, value.replacing.accounts, value.replacing.accounts), appPluralStringResource(R.plurals.backup_follow_count, value.replacing.follows, value.replacing.follows), appPluralStringResource(R.plurals.backup_history_count, value.replacing.history, value.replacing.history), appPluralStringResource(R.plurals.backup_task_count, value.replacing.tasks, value.replacing.tasks)))
            Text(stringResource(R.string.backup_incoming_counts, appPluralStringResource(R.plurals.backup_account_count, value.incoming.accounts, value.incoming.accounts), appPluralStringResource(R.plurals.backup_follow_count, value.incoming.follows, value.incoming.follows), appPluralStringResource(R.plurals.backup_history_count, value.incoming.history, value.incoming.history), appPluralStringResource(R.plurals.backup_task_count, value.incoming.tasks, value.incoming.tasks)))
            Text(stringResource(R.string.backup_reauthenticate))
        } },
        confirmButton = { Button(model::restore, enabled = !busy, modifier = Modifier.heightIn(min = 56.dp)) { Text(stringResource(R.string.backup_restore)) } },
        dismissButton = { OutlinedButton(model::cancelPreview, enabled = !busy, modifier = Modifier.heightIn(min = 56.dp)) { Text(stringResource(R.string.action_cancel)) } }) }
}

@Composable
fun BackupMaintenance(state: BackupState, retry: () -> Unit) {
    if (state.blocked) Dialog(onDismissRequest = {}, properties = DialogProperties(dismissOnBackPress = false, dismissOnClickOutside = false)) {
        Surface(shape = MaterialTheme.shapes.extraLarge) {
            Column(Modifier.padding(24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Text(stringResource(if (state.unavailable) R.string.backup_storage_unavailable else if (state.committed) R.string.backup_finalizing else R.string.backup_restoring), style = MaterialTheme.typography.titleLarge)
                if (state.busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                state.error?.let {
                    Text(stringResource(it.resource()))
                    Button(retry, modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp)) { Text(stringResource(R.string.action_retry)) }
                }
            }
        }
    }
}
private fun BackupError.resource() = when (this) {
    BackupError.INVALID -> R.string.backup_invalid
    BackupError.NEWER_VERSION -> R.string.backup_newer
    BackupError.STORAGE -> R.string.backup_storage
    BackupError.FINALIZING -> R.string.backup_finish_failed
}
