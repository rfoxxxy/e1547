package cc.neonteam.e1547.feature.identity

import cc.neonteam.e1547.core.links.openExternalBrowser
import android.net.Uri
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.*
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.storage.IdentitySummary
import cc.neonteam.e1547.core.network.*
import cc.neonteam.e1547.ui.navigation.*

@Composable
fun AccountsScreen(identities: List<IdentitySummary>, activeId: String?, onSwitch: (String) -> Unit,
    onEdit: (IdentitySummary?) -> Unit, onRemove: (String) -> Unit, modifier: Modifier = Modifier) {
    var removing by remember { mutableStateOf<IdentitySummary?>(null) }
    var menu by remember { mutableStateOf<String?>(null) }
    LazyColumn(modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 16.dp)) {
        identities.groupBy { it.host }.forEach { (host, accounts) ->
            item(key = "host:$host") { Text(Uri.parse(host).authority ?: host, Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary) }
            items(accounts, key = { it.id }) { identity ->
                ListItem(
                    content = { Text(identity.username.ifEmpty { stringResource(R.string.account_guest) }) },
                    supportingContent = if (activeId == identity.id) ({ Text(stringResource(R.string.account_current)) }) else null,
                    leadingContent = { AppIcon(if (activeId == identity.id) R.drawable.ic_check else R.drawable.ic_account) },
                    trailingContent = {
                        Box {
                            IconButton(onClick = { menu = identity.id }) { AppIcon(R.drawable.ic_more, stringResource(R.string.action_edit)) }
                            DropdownMenu(expanded = menu == identity.id, onDismissRequest = { menu = null }) {
                                DropdownMenuItem(text = { Text(stringResource(R.string.action_edit)) }, onClick = { menu = null; onEdit(identity) })
                                DropdownMenuItem(text = { Text(stringResource(R.string.action_remove)) }, onClick = { menu = null; removing = identity })
                            }
                        }
                    },
                    modifier = Modifier.clickable { onSwitch(identity.id) },
                )
            }
        }
        item(key = "add") { TextButton(onClick = { onEdit(null) }, modifier = Modifier.padding(8.dp)) {
            AppIcon(R.drawable.ic_add); Spacer(Modifier.width(8.dp)); Text(stringResource(R.string.action_add_account))
        } }
    }
    removing?.let { identity ->
        AlertDialog(onDismissRequest = { removing = null }, title = { Text(stringResource(R.string.account_remove_title)) },
            text = { Text(stringResource(R.string.account_remove_description, identity.username.ifEmpty { stringResource(R.string.account_guest) })) },
            confirmButton = { Button(onClick = { onRemove(identity.id); removing = null }, colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.error), modifier = Modifier.heightIn(min = 56.dp)) { Text(stringResource(R.string.action_remove)) } },
            dismissButton = { OutlinedButton(onClick = { removing = null }, modifier = Modifier.heightIn(min = 56.dp)) { Text(stringResource(R.string.action_cancel)) } })
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun IdentityEditor(draft: IdentityDraft, onUpdate: ((IdentityDraft) -> IdentityDraft) -> Unit, onSave: () -> Unit,
    onDismiss: () -> Unit, onChallenge: () -> Unit) {
    val context = LocalContext.current
    val network = rememberLocalNetworkAction(draft.host, onSave)
    val busy = draft.saving || network.checking
    fun openSite(path: String) {
        val host = runCatching { cc.neonteam.e1547.core.identity.IdentityValidation.normalizeHost(draft.host) }.getOrNull() ?: return
        openExternalBrowser(context, host + path)
    }
    FullscreenDialog(onDismissRequest = onDismiss) {
        Scaffold(topBar = {
            TopAppBar(title = { Text(stringResource(if (draft.id == null) R.string.action_add_account else R.string.account_edit_title)) },
                navigationIcon = { IconButton(onClick = onDismiss) { AppIcon(R.drawable.ic_back, stringResource(R.string.action_close)) } })
        }, bottomBar = {
            Surface {
                Button(onClick = network.request, enabled = !busy,
                    modifier = Modifier.fillMaxWidth().imePadding().navigationBarsPadding().padding(horizontal = 20.dp, vertical = 12.dp).heightIn(min = 56.dp),
                    shape = MaterialTheme.shapes.extraLarge) {
                    if (busy) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                    else Text(stringResource(if (draft.id != null) R.string.action_save else if (draft.guest) R.string.account_browse_guest else R.string.account_sign_in),
                        style = MaterialTheme.typography.titleMedium)
                }
            }
        }) { padding ->
            Column(Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                LocalNetworkNotice(network)
                OutlinedTextField(value = draft.host, onValueChange = { value -> onUpdate { it.copy(host = value) } },
                    readOnly = draft.id != null, enabled = !busy, label = { Text(stringResource(R.string.account_site)) },
                    supportingText = { Text(stringResource(if (draft.id == null) R.string.account_site_hint else R.string.account_host_locked)) },
                    singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri), modifier = Modifier.fillMaxWidth())
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(selected = !draft.guest, onClick = { onUpdate { it.copy(guest = false) } }, enabled = !busy, label = { Text(stringResource(R.string.account_sign_in)) })
                    FilterChip(selected = draft.guest, onClick = { onUpdate { it.copy(guest = true) } }, enabled = !busy, label = { Text(stringResource(R.string.account_guest)) })
                }
                if (!draft.guest) {
                    OutlinedTextField(value = draft.username, onValueChange = { value -> onUpdate { it.copy(username = value) } },
                        label = { Text(stringResource(R.string.account_username)) }, singleLine = true, enabled = !busy, modifier = Modifier.fillMaxWidth())
                    OutlinedTextField(value = draft.apiKey, onValueChange = { value -> onUpdate { it.copy(apiKey = value) } },
                        label = { Text(stringResource(R.string.account_api_key)) }, singleLine = true, enabled = !busy,
                        visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                        supportingText = if (draft.hasSavedKey) ({ Text(stringResource(R.string.account_key_saved)) }) else null, modifier = Modifier.fillMaxWidth())
                    TextButton(onClick = { openSite("/api_keys") }) { Text(stringResource(R.string.account_api_help)) }
                    TextButton(onClick = { openSite("/users/new") }) { Text(stringResource(R.string.account_sign_up)) }
                }
                OutlinedTextField(value = draft.headers, onValueChange = { value -> onUpdate { it.copy(headers = value) } },
                    label = { Text(stringResource(R.string.account_custom_headers)) }, placeholder = { Text(stringResource(R.string.account_headers_hint)) },
                    supportingText = { Text(stringResource(R.string.account_headers_note)) }, minLines = 2, enabled = !busy, modifier = Modifier.fillMaxWidth())
                draft.error?.let { error ->
                    Text(errorText(error), color = MaterialTheme.colorScheme.error)
                    if (error == AppError.CHALLENGE || error == AppError.NO_COOKIES) TextButton(onClick = onChallenge) { Text(stringResource(R.string.action_verify)) }
                }
            }
        }
    }
}
