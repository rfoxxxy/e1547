package cc.neonteam.e1547.feature.community

import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.api.NativeSession
import cc.neonteam.e1547.core.logs.AppLog
import cc.neonteam.e1547.core.logs.DiagnosticLevel
import cc.neonteam.e1547.core.media.imageRequest
import cc.neonteam.e1547.core.media.remoteMediaUrl
import cc.neonteam.e1547.feature.blacklist.BlacklistMatcher
import cc.neonteam.e1547.feature.blacklist.BlacklistViewModel
import cc.neonteam.e1547.feature.markup.DTextEditor
import cc.neonteam.e1547.feature.posts.PostDText
import cc.neonteam.e1547.feature.posts.blacklistProjection
import cc.neonteam.e1547.ui.navigation.ErrorNotice
import coil3.compose.AsyncImage
import e1547.api.ApiPost
import kotlinx.serialization.json.JsonPrimitive

@Composable
fun MessageEditorScreen(identityId: String, target: MessageTarget, onDone: () -> Unit, onOpenLink: (String) -> Unit, onChallenge: () -> Unit) {
    val activity = LocalActivity.current as ComponentActivity
    val model: MessageEditorViewModel = viewModel(key = "$identityId:message:$target", factory = activity.defaultViewModelProviderFactory)
    LaunchedEffect(model) { model.initialize(target) }
    val state by model.state.collectAsStateWithLifecycle()
    LaunchedEffect(state.saved) { if (state.saved) onDone() }
    val input = if (state.ready) rememberTextFieldState(state.text) else null
    LaunchedEffect(input) { if (input != null) snapshotFlow { input.text.toString() }.collect { if (model.state.value.text != it) model.text(it) } }
    fun submit() { input?.let { model.text(it.text.toString()) }; model.save() }
    Column(Modifier.fillMaxSize()) {
        state.error?.let { ErrorNotice(it, { if (state.ready) submit() else model.load() }, onChallenge) }
        if (state.loading) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (input != null) {
            LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                item { Text(stringResource(if (target.forum) R.string.community_reply_target else R.string.community_comment_target, target.parentId), style = MaterialTheme.typography.titleMedium) }
                if (state.locked) item { Text(stringResource(R.string.forum_locked_hint), color = MaterialTheme.colorScheme.onSurfaceVariant) }
                item { DTextEditor(input, onOpenLink, Modifier.fillMaxWidth(), enabled = !state.saving) }
            }
        } else Spacer(Modifier.weight(1f))
        FlowActions(if (target.editId != null) R.string.action_save else R.string.community_send, state.ready && input?.text?.isNotBlank() == true && !state.locked, state.saving, onDone, ::submit)
    }
}

@Composable
fun ReportScreen(identityId: String, target: ReportTarget, onDone: () -> Unit, onOpenLink: (String) -> Unit,
    onSignIn: () -> Unit, onChallenge: () -> Unit) {
    val activity = LocalActivity.current as ComponentActivity
    val model: ReportViewModel = viewModel(key = "$identityId:report:$target", factory = activity.defaultViewModelProviderFactory)
    LaunchedEffect(model) { model.initialize(target) }
    val state by model.state.collectAsStateWithLifecycle()
    val session by model.sessions.session.collectAsStateWithLifecycle()
    val visibility by model.rules.collectAsStateWithLifecycle()
    val current = session ?: return
    val reason = rememberTextFieldState(state.reason)
    val parent = rememberTextFieldState(state.parent)
    LaunchedEffect(reason, parent) { snapshotFlow { reason.text.toString() to parent.text.toString() }.collect { (text, parentId) -> model.update { it.copy(reason = text, parent = parentId) } } }
    fun submit() { model.update { it.copy(reason = reason.text.toString(), parent = parent.text.toString()) }; model.save() }
    LaunchedEffect(state.saved) { if (state.saved) onDone() }
    Column(Modifier.fillMaxSize()) {
        state.error?.let { ErrorNotice(it, { if (state.ready) submit() else model.load() }, onChallenge) }
        if (state.loading) LinearProgressIndicator(Modifier.fillMaxWidth())
        LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            item { Text(stringResource(R.string.community_target, target.id), style = MaterialTheme.typography.titleMedium) }
            if (target.type == "post" && state.previewGeneration == current.generation) state.post?.let { post ->
                item { ReportPostPreview(post, current, visibility?.takeIf { it.generation == current.generation }?.lines) }
            }
            if (state.preview.isNotBlank()) item { PostDText(state.preview, current, null, onOpenLink) }
            if (target.deletionFlag) {
                item { Text(stringResource(R.string.flag_explanation), style = MaterialTheme.typography.bodyMedium) }
                item { ChoiceField(R.string.community_reason, state.flag, flagReasons, { value -> model.update { it.copy(flag = value) } }) }
                if (state.flag == "inferior") item {
                    OutlinedTextField(state = parent, enabled = !state.saving,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                        label = { Text(stringResource(R.string.flag_parent)) }, supportingText = { Text(stringResource(R.string.flag_parent_hint)) }, lineLimits = TextFieldLineLimits.SingleLine, modifier = Modifier.fillMaxWidth())
                }
            } else {
                if (target.type == "post") item { ChoiceField(R.string.community_category, state.category?.toString().orEmpty(), reportReasons, { value -> model.update { it.copy(category = value.toIntOrNull()) } }) }
                item { OutlinedTextField(state = reason, enabled = !state.saving,
                    label = { Text(stringResource(R.string.community_reason)) }, modifier = Modifier.fillMaxWidth(), lineLimits = TextFieldLineLimits.MultiLine(minHeightInLines = 4, maxHeightInLines = 12)) }
            }
        }
        FlowActions(if (current.identity.isGuest) R.string.account_sign_in else if (target.deletionFlag) R.string.flag_submit else R.string.community_report,
            current.identity.isGuest || state.valid(target), state.saving, onDone, if (current.identity.isGuest) onSignIn else ::submit)
    }
}

@Composable
private fun ReportPostPreview(post: ApiPost, session: NativeSession, rules: List<String>?) {
    val url = remoteMediaUrl(post.previewUrl)
    val hidden = rules != null && BlacklistMatcher.denies(post.blacklistProjection(), rules)
    val status = when {
        rules == null -> null
        hidden -> R.string.posts_hidden
        post.deleted -> R.string.posts_deleted
        url == null -> R.string.posts_unavailable
        else -> null
    }
    LaunchedEffect(session.generation, post.id, rules == null, status) {
        reportPreviewLog(post.id, session.generation, when {
            rules == null -> "preview.awaiting_rules"
            hidden -> "preview.hidden"
            post.deleted -> "preview.deleted"
            url == null -> "preview.unavailable"
            else -> "preview.requested"
        })
    }
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Surface(Modifier.widthIn(max = 480.dp).fillMaxWidth(), shape = MaterialTheme.shapes.medium, color = MaterialTheme.colorScheme.surfaceContainerHigh) {
            Box(Modifier.fillMaxWidth().height(200.dp), contentAlignment = Alignment.Center) {
                when {
                    rules == null -> CircularProgressIndicator(Modifier.size(24.dp))
                    status != null -> Text(stringResource(status), Modifier.padding(16.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
                    else -> {
                        val context = LocalContext.current
                        val width = with(LocalDensity.current) { 480.dp.roundToPx() }
                        val request = remember(context, session.generation, url, width) { imageRequest(context, session, url, width) }
                        var failed by remember(session.generation, post.id, url) { mutableStateOf(false) }
                        if (failed) Text(stringResource(R.string.posts_unavailable), Modifier.padding(16.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        else AsyncImage(request, stringResource(R.string.posts_post_title, post.id), contentScale = ContentScale.Fit, modifier = Modifier.fillMaxSize(),
                            onSuccess = { reportPreviewLog(post.id, session.generation, "preview.loaded") },
                            onError = { failed = true; reportPreviewLog(post.id, session.generation, "preview.failed") })
                    }
                }
            }
        }
    }
}

private fun reportPreviewLog(id: Long, generation: Long, event: String) = AppLog.record(DiagnosticLevel.DEBUG, "Report", event,
    mapOf("id" to JsonPrimitive(id), "generation" to JsonPrimitive(generation)))

@Composable
fun BlacklistScreen(identityId: String, onDone: () -> Unit, onChallenge: () -> Unit) {
    val activity = LocalActivity.current as ComponentActivity
    val model: BlacklistViewModel = viewModel(key = "$identityId:blacklist", factory = activity.defaultViewModelProviderFactory)
    val state by model.state.collectAsStateWithLifecycle()
    val session by model.sessions.session.collectAsStateWithLifecycle()
    var sync by rememberSaveable { mutableStateOf(false) }
    val input = if (state.ready) rememberTextFieldState(state.text) else null
    LaunchedEffect(input) { if (input != null) snapshotFlow { input.text.toString() }.collect { if (model.state.value.text != it) model.text(it) } }
    fun submit() { input?.let { model.text(it.text.toString()) }; model.save(sync) }
    LaunchedEffect(state.saved) { if (state.saved) onDone() }
    Column(Modifier.fillMaxSize()) {
        state.error?.let { ErrorNotice(it, ::submit, onChallenge) }
        if (!state.ready) LinearProgressIndicator(Modifier.fillMaxWidth())
        LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item { Text(stringResource(R.string.blacklist_help), style = MaterialTheme.typography.bodyMedium) }
            if (input != null) item { OutlinedTextField(state = input, enabled = !state.busy, modifier = Modifier.fillMaxWidth().heightIn(min = 240.dp, max = 480.dp), label = { Text(stringResource(R.string.nav_blacklist)) }) }
            if (session?.identity?.isGuest == false) {
                item { ListItem(content = { Text(stringResource(R.string.blacklist_push)) }, supportingContent = { Text(stringResource(R.string.blacklist_push_hint)) }, trailingContent = { Switch(sync, { sync = it }, enabled = !state.busy) }) }
                item { OutlinedButton(onClick = { model.pull { text -> input?.edit { replace(0, length, text); selection = TextRange(text.length) } } }, enabled = !state.busy, modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp)) { Text(stringResource(R.string.blacklist_pull)) } }
            }
        }
        FlowActions(R.string.action_save, state.ready, state.busy, onDone, ::submit)
    }
}

private val reportReasons = listOf("" to R.string.community_choose, "6" to R.string.report_rating, "5" to R.string.report_file,
    "4" to R.string.report_sources, "3" to R.string.report_description, "2" to R.string.report_notes, "1" to R.string.report_tags)
private val flagReasons = listOf("" to R.string.community_choose, "uploading_guidelines" to R.string.flag_guidelines,
    "young_human" to R.string.flag_young, "dnp_artist" to R.string.flag_dnp, "pay_content" to R.string.flag_pay,
    "trace" to R.string.flag_trace, "previously_deleted" to R.string.flag_deleted, "real_porn" to R.string.flag_real,
    "corrupt" to R.string.flag_corrupt, "inferior" to R.string.flag_inferior)
