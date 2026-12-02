package cc.neonteam.e1547.feature.about

import android.content.Context
import android.os.SystemClock
import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import cc.neonteam.e1547.BuildConfig
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.storage.GlobalPreferences
import cc.neonteam.e1547.core.storage.GlobalSettings
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

class DeveloperUnlock {
    private var last: Long? = null
    private var count = 0
    fun tap(now: Long): Boolean {
        if (last?.let { now - it > 2_000 || now < it } != false) count = 0
        last = now; count++
        return (count == 7).also { if (it) count = 0 }
    }
}

/** These URLs are attribution only. Native release/support/donation endpoints are intentionally unset. */
object NativeProductDestinations {
    val releases: String? = null
    val support: String? = null
    val community: String? = null
    val donations: String? = null
    val donorFeed: String? = null
    const val originalSource = "https://github.com/clynamic/e1547"
}
@Serializable data class OriginalProjectDonor(val name: String)
data class NativeLicense(val name: String, val license: String, val asset: String, val source: String)
private val licenses = listOf(
    NativeLicense("e1547", "GPL-3.0", "e1547-LICENSE.txt", NativeProductDestinations.originalSource),
    NativeLicense("AndroidX · Compose · Room · WorkManager · Navigation · Media3", "Apache-2.0", "Apache-2.0.txt", "https://android.googlesource.com/platform/frameworks/support/"),
    NativeLicense("Kotlin · Ktor · kotlinx", "Apache-2.0", "Apache-2.0.txt", "https://github.com/JetBrains/kotlin"),
    NativeLicense("Coil", "Apache-2.0", "Apache-2.0.txt", "https://github.com/coil-kt/coil"),
    NativeLicense("Telephoto", "Apache-2.0", "Apache-2.0.txt", "https://github.com/saket/telephoto"),
    NativeLicense("Dagger · Hilt", "Apache-2.0", "Apache-2.0.txt", "https://github.com/google/dagger"),
)

@HiltViewModel class AboutViewModel @Inject constructor(
    @ApplicationContext private val context: Context, private val preferences: GlobalPreferences,
) : ViewModel() {
    val settings = preferences.settings.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), GlobalSettings())
    private val mutableDonors = MutableStateFlow<List<OriginalProjectDonor>>(emptyList())
    val donors = mutableDonors.asStateFlow()
    private val mutableVersion = MutableStateFlow(BuildConfig.VERSION_NAME to BuildConfig.VERSION_CODE.toLong())
    val version = mutableVersion.asStateFlow()
    private val mutableError = MutableStateFlow(false)
    val failed = mutableError.asStateFlow()
    private val unlock = DeveloperUnlock()
    init { viewModelScope.launch {
        try {
            val data = withContext(Dispatchers.IO) {
                @Suppress("DEPRECATION") val info = context.packageManager.getPackageInfo(context.packageName, 0)
                val donors = context.assets.open("about/original-project-donors.json").bufferedReader().use { it.readText() }
                Triple(info.versionName ?: BuildConfig.VERSION_NAME, info.longVersionCode,
                    Json { ignoreUnknownKeys = true }.decodeFromString<List<OriginalProjectDonor>>(donors))
            }
            mutableVersion.value = data.first to data.second; mutableDonors.value = data.third
        } catch (error: Exception) { if (error is CancellationException) throw error; mutableError.value = true }
    } }
    fun logoTap() {
        if (!unlock.tap(SystemClock.elapsedRealtime())) return
        viewModelScope.launch {
            try { preferences.developerMode(true) } catch (error: Exception) { if (error is CancellationException) throw error; mutableError.value = true }
        }
    }
    suspend fun license(value: NativeLicense): String = withContext(Dispatchers.IO) {
        context.assets.open("about/${value.asset}").bufferedReader().use { it.readText() }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable fun AboutScreen(onOpenLogs: () -> Unit, modifier: Modifier = Modifier) {
    val activity = LocalActivity.current as ComponentActivity
    val model: AboutViewModel = viewModel(factory = activity.defaultViewModelProviderFactory)
    val settings by model.settings.collectAsStateWithLifecycle()
    val donors by model.donors.collectAsStateWithLifecycle()
    val version by model.version.collectAsStateWithLifecycle()
    val failed by model.failed.collectAsStateWithLifecycle()
    val uri = LocalUriHandler.current
    var license by remember { mutableStateOf<NativeLicense?>(null) }
    var showDonors by rememberSaveable { mutableStateOf(false) }
    var releaseNotes by rememberSaveable { mutableStateOf(false) }
    var linkFailed by remember { mutableStateOf(false) }
    fun open(url: String) { runCatching { uri.openUri(url) }.onFailure { linkFailed = true } }
    LazyColumn(modifier.fillMaxSize()) {
        item {
            Column(Modifier.fillMaxWidth().padding(24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Image(painterResource(R.drawable.ic_launcher_foreground), stringResource(R.string.about_native_icon),
                    Modifier.size(96.dp).clickable(onClick = model::logoTap))
                Text(stringResource(R.string.app_name), style = MaterialTheme.typography.headlineMedium)
                Text(stringResource(R.string.about_native_version, version.first, version.second))
                Text(stringResource(R.string.about_native_description), style = MaterialTheme.typography.bodyMedium)
            }
        }
        item { ListItem(content = { Text(stringResource(R.string.about_native_release_notes)) }, modifier = Modifier.clickable { releaseNotes = true }) }
        item { HorizontalDivider(); Text(stringResource(R.string.about_native_attribution), Modifier.padding(16.dp), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary) }
        item { ListItem(content = { Text(stringResource(R.string.about_native_original_source)) }, supportingContent = {
            Text(stringResource(R.string.about_native_original_help))
        }, modifier = Modifier.clickable { open(NativeProductDestinations.originalSource) }) }
        item { ListItem(content = { Text(stringResource(R.string.about_native_supporters)) }, modifier = Modifier.clickable { showDonors = true }) }
        item { Text(stringResource(R.string.about_native_licenses), Modifier.padding(16.dp), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary) }
        items(licenses, key = { it.name }) { item -> ListItem(content = { Text(item.name) }, supportingContent = { Text(item.license) }, modifier = Modifier.clickable { license = item }) }
        item { ListItem(content = { Text(stringResource(R.string.about_native_sqlite)) }, supportingContent = {
            Text(stringResource(R.string.about_native_public_domain))
        }, modifier = Modifier.clickable { open("https://www.sqlite.org/copyright.html") }) }
        if (settings.developerMode) {
            item { HorizontalDivider(); Text(stringResource(R.string.about_native_developer_enabled), Modifier.padding(16.dp), style = MaterialTheme.typography.labelLarge) }
            item { ListItem(content = { Text(stringResource(R.string.diagnostics_open)) }, modifier = Modifier.clickable(onClick = onOpenLogs)) }
        }
        if (failed || linkFailed) item { Text(stringResource(R.string.about_native_failed), Modifier.padding(16.dp), color = MaterialTheme.colorScheme.error) }
    }
    if (showDonors) ModalBottomSheet(onDismissRequest = { showDonors = false }) {
        LazyColumn(Modifier.fillMaxHeight(0.8f)) {
            item { Text(stringResource(R.string.about_native_supporters_help), Modifier.padding(16.dp)) }
            items(donors, key = { it.name }) { ListItem(content = { Text(it.name) }) }
            if (donors.isEmpty()) item { Text(stringResource(R.string.about_native_donors_empty), Modifier.padding(16.dp)) }
        }
    }
    if (releaseNotes) AlertDialog(onDismissRequest = { releaseNotes = false }, title = { Text(stringResource(R.string.about_native_release_notes)) },
        text = { Text(stringResource(R.string.about_native_release_text)) }, confirmButton = {
            TextButton(onClick = { releaseNotes = false }) { Text(stringResource(R.string.action_close)) }
        })
    license?.let { selected ->
        var text by remember(selected) { mutableStateOf<String?>(null) }
        var error by remember(selected) { mutableStateOf(false) }
        LaunchedEffect(selected) {
            try { text = model.license(selected) } catch (failure: Exception) { if (failure is CancellationException) throw failure; error = true }
        }
        ModalBottomSheet(onDismissRequest = { license = null }) {
            Column(Modifier.fillMaxHeight(0.9f).padding(horizontal = 16.dp)) {
                Text(selected.name, style = MaterialTheme.typography.titleLarge)
                TextButton(onClick = { open(selected.source) }) { Text(stringResource(R.string.about_native_dependency_source)) }
                if (error) Text(stringResource(R.string.about_native_failed))
                else if (text == null) CircularProgressIndicator()
                else SelectionContainer(Modifier.weight(1f).verticalScroll(rememberScrollState())) { Text(requireNotNull(text), style = MaterialTheme.typography.bodySmall) }
            }
        }
    }
}
