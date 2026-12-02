package cc.neonteam.e1547.core.network

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import cc.neonteam.e1547.R
import java.net.InetAddress
import java.net.URI
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private const val LOCAL_NETWORK = "android.permission.ACCESS_LOCAL_NETWORK"
data class LocalNetworkAction(val request: () -> Unit, val checking: Boolean, val denied: Boolean, val settings: () -> Unit)

/** Called only by explicit user actions. Startup and background work never launch permission UI. */
@Composable
fun rememberLocalNetworkAction(host: String, onAllowed: () -> Unit): LocalNetworkAction {
    val context = LocalContext.current
    val currentAction by rememberUpdatedState(onAllowed)
    val currentHost by rememberUpdatedState(host)
    val scope = rememberCoroutineScope()
    var checking by remember { mutableStateOf(false) }
    var denied by remember(host) { mutableStateOf(false) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        denied = !allowed
        if (allowed) currentAction()
    }
    return LocalNetworkAction(request = {
        if (!checking) scope.launch {
            checking = true
            try {
                val needs = Build.VERSION.SDK_INT >= 37 && ContextCompat.checkSelfPermission(context, LOCAL_NETWORK) != PackageManager.PERMISSION_GRANTED && localHost(host)
                if (host != currentHost) return@launch
                denied = false
                if (needs) launcher.launch(LOCAL_NETWORK) else currentAction()
            } finally { checking = false }
        }
    }, checking = checking, denied = denied, settings = {
        context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}")))
    })
}

private suspend fun localHost(value: String): Boolean = withContext(Dispatchers.IO) {
    val host = runCatching { URI(value.trim()).host?.removePrefix("[")?.removeSuffix("]")?.lowercase() }.getOrNull() ?: return@withContext false
    if (host in setOf("e621.net", "e926.net", "localhost", "127.0.0.1", "::1")) return@withContext false
    if (host.endsWith(".local") || host.endsWith(".home.arpa") || '.' !in host && ':' !in host) return@withContext true
    runCatching { InetAddress.getAllByName(host).any { it.isSiteLocalAddress || it.isLinkLocalAddress || it.address.let { bytes -> bytes.size == 16 && bytes[0].toInt() and 0xfe == 0xfc } } }.getOrDefault(false)
}

@Composable
fun LocalNetworkNotice(action: LocalNetworkAction) {
    if (action.denied) Column(Modifier.fillMaxWidth().padding(16.dp)) {
        Text(stringResource(R.string.local_network_denied), color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodyMedium)
        TextButton(onClick = action.settings) { Text(stringResource(R.string.local_network_settings)) }
    }
}
