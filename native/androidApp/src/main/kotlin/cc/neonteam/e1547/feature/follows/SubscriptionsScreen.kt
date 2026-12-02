package cc.neonteam.e1547.feature.follows

import android.Manifest
import android.os.Build
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import cc.neonteam.e1547.E1547Application
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.media.imageRequest
import cc.neonteam.e1547.core.selection.allAvailableSelected
import cc.neonteam.e1547.core.selection.toggleAvailableSelection
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.blacklist.BlacklistMatcher
import cc.neonteam.e1547.feature.community.*
import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.ui.navigation.*
import coil3.compose.AsyncImage
import cc.neonteam.e1547.feature.pools.PoolReaderLocation
import cc.neonteam.e1547.core.logs.AppLog
import cc.neonteam.e1547.core.logs.DiagnosticLevel
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive

internal fun savedExpressionRoute(expression: String, unseen: Int): Route {
    val poolId = Regex("^pool:(\\d+)$").matchEntire(expression)?.groupValues?.get(1)?.toLongOrNull()
    return if (poolId != null) Route(Destination.POOL_POSTS, Json.encodeToString(PoolReaderLocation(poolId, newest = unseen > 0)))
        else Route(Destination.SEARCH, expression)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FollowsScreen(identityId: String, bookmarks: Boolean, selected: Int, onSelect: (Int) -> Unit, onSearch: (String) -> Unit,
    onPost: (Long) -> Unit, onOpenLink: (String) -> Unit, onChallenge: () -> Unit, onSignIn: () -> Unit, onReport: (ReportTarget) -> Unit,
    onOpenFollow: (Route) -> Unit = { onSearch(it.argument.orEmpty()) }) {
    val activity = LocalActivity.current as ComponentActivity
    val model: FollowsViewModel = viewModel(key = "$identityId:follows", factory = activity.defaultViewModelProviderFactory)
    LaunchedEffect(model, identityId) { model.initialize(identityId) }
    val rows by model.rows.collectAsStateWithLifecycle()
    val loaded by model.loaded.collectAsStateWithLifecycle()
    val settings by model.settings.collectAsStateWithLifecycle()
    val preferences by model.preferences.collectAsStateWithLifecycle()
    val sessions by model.sessions.session.collectAsStateWithLifecycle()
    val syncs by model.sync.state.collectAsStateWithLifecycle()
    val sync = syncs[identityId] ?: FollowSyncState()
    val error by model.error.collectAsStateWithLifecycle()
    val saving by model.saving.collectAsStateWithLifecycle()
    var editor by rememberSaveable(identityId) { mutableStateOf(false) }
    var bulk by rememberSaveable(identityId) { mutableStateOf(false) }
    var editingId by rememberSaveable(identityId) { mutableStateOf<Long?>(null) }
    val editing = rows.firstOrNull { it.id == editingId }
    val context = LocalContext.current
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { (context.applicationContext as E1547Application).followNotifications.retryDelivery() }
    fun requestNotifications() { if (Build.VERSION.SDK_INT >= 33) permission.launch(Manifest.permission.POST_NOTIFICATIONS) }
    val candidates = rows.filter { (it.type == SavedExpressionType.BOOKMARK) == bookmarks }
    var fallbackToAll by rememberSaveable(identityId, bookmarks, selected, settings.unseenFollowsOnly) { mutableStateOf(false) }
    val filterUnseen = !bookmarks && settings.unseenFollowsOnly && !fallbackToAll
    val shown = candidates.filter { !filterUnseen || it.unseen > 0 }
    var selection by remember(identityId, bookmarks, selected) { mutableStateOf(setOf<Long>()) }
    LaunchedEffect(shown) { selection = selection.intersect(shown.map { it.id }.toSet()) }
    BackHandler(selection.isNotEmpty()) { selection = emptySet() }
    SelectionBackHandler(bookmarks || selected == 1, { selection.isNotEmpty() }, { selection = emptySet() })
    LaunchedEffect(filterUnseen, candidates, sync.running, loaded, selected) {
        if (loaded && selected == 1 && filterUnseen && !sync.running && candidates.none { it.unseen > 0 }) fallbackToAll = true
    }
    val tabState = androidx.compose.runtime.saveable.rememberSaveableStateHolder()
    Column {
        if (!bookmarks) SecondaryTabRow(selected) {
            Tab(selected == 0, { onSelect(0) }, text = { Text(stringResource(R.string.nav_timeline)) })
            Tab(selected == 1, { onSelect(1) }, text = { Text(stringResource(R.string.nav_subscriptions)) })
        }
        tabState.SaveableStateProvider(if (bookmarks) "bookmarks" else selected.toString()) {
        if (!bookmarks && selected == 0) {
            PostsScreen(identityId, "timeline", onOpenPost = onPost, onChallenge = onChallenge, onOpenLink = onOpenLink, onSignIn = onSignIn, onReport = onReport, onSearch = onSearch)
        } else {
            Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                if (!bookmarks) FilterChip(settings.unseenFollowsOnly, { model.unseen(!settings.unseenFollowsOnly) }, label = { Text(stringResource(R.string.follow_unseen)) })
                Spacer(Modifier.weight(1f))
                IconButton(onClick = { editingId = null; editor = true }, enabled = !saving) { AppIcon(R.drawable.ic_add, stringResource(R.string.follow_add)) }
                var menu by remember { mutableStateOf(false) }
                Box {
                    IconButton(onClick = { menu = true }) { AppIcon(R.drawable.ic_more, stringResource(R.string.follow_actions)) }
                    DropdownMenu(menu, { menu = false }) {
                        DropdownMenuItem(text = { Text(stringResource(if (allAvailableSelected(shown.map { it.id }, selection)) R.string.action_deselect_all else R.string.follow_select_all)) },
                            enabled = shown.isNotEmpty() && !saving, onClick = { menu = false; selection = toggleAvailableSelection(shown.map { it.id }, selection) })
                        DropdownMenuItem(text = { Text(stringResource(R.string.follow_edit_lists)) }, onClick = { menu = false; bulk = true })
                        DropdownMenuItem(text = { Text(stringResource(R.string.follow_mark_all_read)) }, onClick = { menu = false; model.readAll() })
                        DropdownMenuItem(text = { Text(stringResource(R.string.follow_force_sync)) }, onClick = { menu = false; model.refresh() })
                    }
                }
            }
            (error ?: sync.error)?.let { ErrorNotice(it, { model.refresh() }, onChallenge) }
            if (sync.running) Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                LinearProgressIndicator(progress = { if (sync.total == 0) 0f else sync.completed.toFloat() / sync.total }, modifier = Modifier.weight(1f).padding(top = 24.dp))
                TextButton(onClick = model::cancel) { Text(stringResource(R.string.action_cancel)) }
            }
            PullToRefreshBox(sync.running, { model.refresh() }, Modifier.weight(1f)) {
                LazyColumn(Modifier.fillMaxSize()) {
                    if (shown.isEmpty()) item { Text(stringResource(R.string.follows_empty), Modifier.padding(24.dp)) }
                    items(shown, key = { it.id }) { row ->
                        var menu by remember { mutableStateOf(false) }
                        ListItem(content = { Text(row.title ?: row.expression.replace('_', ' ')) },
                            supportingContent = { Text(if (row.alias == null) row.expression else "${row.expression} → ${row.alias}") },
                            leadingContent = {
                                if (selection.isNotEmpty()) Checkbox(row.id in selection, enabled = !saving,
                                    onCheckedChange = { selection = if (row.id in selection) selection - row.id else selection + row.id })
                                else FollowThumbnail(row, sessions, preferences?.blacklist?.lines().orEmpty())
                            },
                            trailingContent = { Row {
                                if (row.unseen > 0) Badge { Text(row.unseen.toString() + if (row.unseen >= 5) "+" else "") }
                                Box {
                                    IconButton(onClick = { menu = true }, enabled = !saving) { AppIcon(R.drawable.ic_more, stringResource(R.string.follow_actions)) }
                                    DropdownMenu(menu, { menu = false }) {
                                        DropdownMenuItem(text = { Text(stringResource(R.string.action_edit)) }, onClick = { menu = false; editingId = row.id; editor = true })
                                        DropdownMenuItem(text = { Text(stringResource(R.string.follow_mark_read)) }, onClick = { menu = false; model.read(row) })
                                        DropdownMenuItem(text = { Text(stringResource(R.string.action_remove)) }, onClick = { menu = false; model.remove(row) })
                                        DropdownMenuItem(text = { Text(stringResource(R.string.community_share)) }, onClick = { menu = false; shareText(context, sessions?.identity?.host.orEmpty() + "/posts?tags=" + android.net.Uri.encode(row.expression)) })
                                    }
                                }
                            } }, modifier = Modifier.combinedClickable(enabled = !saving, onClick = {
                                if (selection.isNotEmpty()) selection = if (row.id in selection) selection - row.id else selection + row.id
                                else {
                                    val destination = savedExpressionRoute(row.expression, row.unseen)
                                    AppLog.record(DiagnosticLevel.DEBUG, "follows", "saved.open", mapOf(
                                        "destination" to JsonPrimitive(destination.destination.name), "unseen" to JsonPrimitive(row.unseen > 0)))
                                    onOpenFollow(destination)
                                }
                            }, onLongClick = { selection = if (row.id in selection) selection - row.id else selection + row.id }))
                    }
                }
            }
            if (selection.isNotEmpty()) Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                verticalAlignment = androidx.compose.ui.Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(stringResource(R.string.follow_selected, selection.size), Modifier.weight(1f))
                TextButton(onClick = { selection = emptySet() }, enabled = !saving) { Text(stringResource(R.string.action_cancel)) }
                Box {
                    var menu by remember { mutableStateOf(false) }
                    IconButton(onClick = { menu = true }, enabled = !saving) { AppIcon(R.drawable.ic_more, stringResource(R.string.follow_selected_actions)) }
                    DropdownMenu(menu, { menu = false }) {
                        followModes.forEach { (type, label) ->
                            DropdownMenuItem(text = { Text(stringResource(label)) }, onClick = {
                                menu = false
                                val mode = SavedExpressionType.valueOf(type)
                                if (mode == SavedExpressionType.NOTIFY) requestNotifications()
                                model.changeTypes(selection, mode) { selection = emptySet() }
                            })
                        }
                        DropdownMenuItem(text = { Text(stringResource(R.string.follow_mark_read)) },
                            enabled = shown.any { it.id in selection && it.unseen > 0 }, onClick = {
                                menu = false; model.readSelected(selection) { selection = emptySet() }
                            })
                        DropdownMenuItem(text = { Text(stringResource(R.string.action_remove)) }, onClick = {
                            menu = false; model.removeSelected(selection) { selection = emptySet() }
                        })
                    }
                }
            }
        }
    }
    }
    if (editor && (editingId == null || editing != null)) FollowEditor(editing, bookmarks, saving, error, onDismiss = { editor = false }, onSave = { expression, title, type ->
        if (type == SavedExpressionType.NOTIFY) requestNotifications()
        model.save(editing, expression, title, type) { editor = false }
    })
    if (bulk) FollowListsEditor(rows, saving, error, { bulk = false }) { values ->
        if (values[SavedExpressionType.NOTIFY].orEmpty().any(String::isNotBlank)) requestNotifications()
        model.saveLists(values) { bulk = false }
    }
}

@Composable
private fun FollowThumbnail(row: SavedExpressionRecord, session: NativeSession?, rules: List<String>) {
    val url by produceState<String?>(null, row.latest, session?.generation, rules) {
        value = null
        if (session != null && row.latest != null) {
            val post = session.client.awaitPost(requireNotNull(row.latest)).post
            if (post != null && !BlacklistMatcher.denies(post.blacklistProjection(), rules)) value = post.sampleUrl ?: post.previewUrl
        }
    }
    if (url != null && session != null) AsyncImage(imageRequest(LocalContext.current, session, url, 160), null,
        modifier = Modifier.size(64.dp).clip(RoundedCornerShape(8.dp)), contentScale = ContentScale.Crop)
    else AppIcon(R.drawable.ic_follows, modifier = Modifier.size(48.dp).padding(10.dp))
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FollowEditor(row: SavedExpressionRecord?, bookmark: Boolean, saving: Boolean, error: cc.neonteam.e1547.AppError?, onDismiss: () -> Unit,
    onSave: (String, String?, SavedExpressionType) -> Unit) {
    val expression = rememberTextFieldState(row?.expression.orEmpty())
    val title = rememberTextFieldState(row?.title.orEmpty())
    var type by rememberSaveable { mutableStateOf(row?.type ?: if (bookmark) SavedExpressionType.BOOKMARK else SavedExpressionType.UPDATE) }
    // Fully expanded with scrollable fields so Save stays reachable on short screens and above the keyboard.
    ModalBottomSheet(onDismissRequest = { if (!saving) onDismiss() }, sheetState = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded))) {
        Column {
            Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).fillMaxWidth().padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(R.string.follow_edit), style = MaterialTheme.typography.titleLarge)
                OutlinedTextField(state = expression, label = { Text(stringResource(R.string.follow_expression)) }, modifier = Modifier.fillMaxWidth(), enabled = !saving)
                if (!FollowRules.isSingle(expression.text.toString())) OutlinedTextField(state = title, label = { Text(stringResource(R.string.follow_title)) }, modifier = Modifier.fillMaxWidth(), enabled = !saving)
                ChoiceField(R.string.follow_mode, type.name, followModes, { type = SavedExpressionType.valueOf(it) })
                error?.let { Text(stringResource(R.string.error_storage), color = MaterialTheme.colorScheme.error) }
            }
            FlowActions(R.string.action_save, row != null || expression.text.isNotBlank(), saving, onDismiss) { onSave(expression.text.toString(), title.text.toString(), type) }
        }
    }
}
private val followModes = listOf("NOTIFY" to R.string.follow_notify, "UPDATE" to R.string.follow_subscribe, "BOOKMARK" to R.string.nav_bookmarks)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FollowListsEditor(rows: List<SavedExpressionRecord>, saving: Boolean, error: cc.neonteam.e1547.AppError?, onDismiss: () -> Unit,
    onSave: (Map<SavedExpressionType, List<String>>) -> Unit) {
    val notify = rememberTextFieldState(rows.filter { it.type == SavedExpressionType.NOTIFY }.joinToString("\n") { it.expression })
    val update = rememberTextFieldState(rows.filter { it.type == SavedExpressionType.UPDATE }.joinToString("\n") { it.expression })
    val bookmark = rememberTextFieldState(rows.filter { it.type == SavedExpressionType.BOOKMARK }.joinToString("\n") { it.expression })
    ModalBottomSheet(onDismissRequest = { if (!saving) onDismiss() }, sheetState = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded))) {
        Column(Modifier.fillMaxHeight(0.9f)) {
            // A plain scrolling column: a lazy list could drop the field being edited when the keyboard shrinks it.
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Text(stringResource(R.string.follow_edit_lists), style = MaterialTheme.typography.titleLarge)
                Text(stringResource(R.string.follow_lines_hint))
                listOf(R.string.follow_notify to notify, R.string.follow_subscribe to update, R.string.nav_bookmarks to bookmark).forEach { (title, state) ->
                    OutlinedTextField(state = state, label = { Text(stringResource(title)) }, modifier = Modifier.fillMaxWidth().heightIn(min = 140.dp, max = 240.dp), enabled = !saving)
                }
                error?.let { Text(stringResource(R.string.error_storage), color = MaterialTheme.colorScheme.error) }
            }
            FlowActions(R.string.action_save, true, saving, onDismiss) { onSave(mapOf(SavedExpressionType.NOTIFY to notify.text.lines(), SavedExpressionType.UPDATE to update.text.lines(), SavedExpressionType.BOOKMARK to bookmark.text.lines())) }
        }
    }
}
