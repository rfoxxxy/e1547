package cc.neonteam.e1547.feature.settings

import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.identity.IdentityRepository
import cc.neonteam.e1547.core.storage.GlobalPreferences
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*

@OptIn(ExperimentalCoroutinesApi::class)
@HiltViewModel
class ReadingSettingsViewModel @Inject constructor(private val sessions: ApiSessionProvider, private val identities: IdentityRepository,
    private val globals: GlobalPreferences) : ViewModel() {
    val account = sessions.session.flatMapLatest { session -> if (session == null) flowOf(null) else identities.preferences(session.identity.id) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    val beta = globals.settings.map { it.showBetaUpdates }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), false)
    fun beta(value: Boolean) { viewModelScope.launch { globals.showBetaUpdates(value) } }
    fun save(id: String, field: String, value: String) { viewModelScope.launch {
        if (field == "home") identities.homeTags(id, value) else value.toIntOrNull()?.takeIf { it > 0 }?.let { identities.pageSize(id, it) }
    } }
}

@Composable
fun ReadingSettings(modifier: Modifier = Modifier) {
    val activity = LocalActivity.current as ComponentActivity
    val model: ReadingSettingsViewModel = viewModel(factory = activity.defaultViewModelProviderFactory)
    val account by model.account.collectAsStateWithLifecycle()
    val beta by model.beta.collectAsStateWithLifecycle()
    var editor by remember { mutableStateOf<Pair<String, String>?>(null) }
    Column(modifier) {
        Text(stringResource(R.string.settings_reading), Modifier.padding(16.dp), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
        account?.let { value ->
            ListItem(content = { Text(stringResource(R.string.settings_home_tags)) }, supportingContent = { Text(value.homeTags.ifBlank { stringResource(R.string.settings_home_tags_empty) }) },
                modifier = Modifier.clickable { editor = "home" to value.homeTags })
            ListItem(content = { Text(stringResource(R.string.settings_page_size)) }, supportingContent = { Text(value.perPage.toString()) },
                modifier = Modifier.clickable { editor = "page" to value.perPage.toString() })
        }
        ListItem(content = { Text(stringResource(R.string.settings_beta)) }, supportingContent = { Text(stringResource(R.string.settings_beta_unconfigured)) },
            trailingContent = { Switch(beta, model::beta) })
    }
    val item = editor
    val owner = account?.identityId
    if (item != null && owner != null) key(owner, item.first) {
        val text = rememberTextFieldState(item.second)
        val valid = item.first == "home" || text.text.toString().toIntOrNull()?.let { it > 0 } == true
        AlertDialog(onDismissRequest = { editor = null }, title = { Text(stringResource(if (item.first == "home") R.string.settings_home_tags else R.string.settings_page_size)) },
            text = { OutlinedTextField(state = text, lineLimits = TextFieldLineLimits.SingleLine,
                keyboardOptions = KeyboardOptions(keyboardType = if (item.first == "page") KeyboardType.Number else KeyboardType.Text),
                isError = !valid, supportingText = { if (!valid) Text(stringResource(R.string.settings_positive_number)) }) },
            confirmButton = { TextButton({ model.save(owner, item.first, text.text.toString()); editor = null }, enabled = valid) { Text(stringResource(R.string.action_save)) } },
            dismissButton = { TextButton({ editor = null }) { Text(stringResource(R.string.action_cancel)) } })
    }
}
