package cc.neonteam.e1547.feature.community

import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.style.TextAlign
import cc.neonteam.e1547.core.resources.appPluralStringResource
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.media.imageRequest
import cc.neonteam.e1547.core.media.remoteMediaUrl
import cc.neonteam.e1547.core.storage.SavedExpressionType
import cc.neonteam.e1547.core.storage.byExpression
import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.ui.navigation.ErrorNotice
import cc.neonteam.e1547.ui.navigation.displayDateTime
import coil3.compose.AsyncImage

@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
fun DiscoveryScreen(identityId: String, kind: DiscoveryKind, lookup: String, onOpenLink: (String) -> Unit,
    onSearch: (String) -> Unit, onReport: (ReportTarget) -> Unit, onSignIn: () -> Unit, onChallenge: () -> Unit,
    originatingQuery: String? = null, onChangeQuery: ((String) -> Unit)? = null) {
    val activity = LocalActivity.current as ComponentActivity
    val model: DiscoveryViewModel = viewModel(key = "$identityId:discovery:$kind:$lookup", factory = activity.defaultViewModelProviderFactory)
    LaunchedEffect(model) { model.initialize(kind, lookup) }
    val notificationContext = LocalContext.current
    val notificationPermission = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.RequestPermission()) {
        (notificationContext.applicationContext as cc.neonteam.e1547.E1547Application).followNotifications.retryDelivery()
    }
    val state by model.state.collectAsStateWithLifecycle()
    val preferences by model.preferences.collectAsStateWithLifecycle()
    val saved by model.saved.collectAsStateWithLifecycle()
    val session by model.sessions.session.collectAsStateWithLifecycle()
    val current = session ?: return
    val rules = preferences?.blacklist?.lines()
    Column(Modifier.fillMaxSize()) {
        state.error?.let { ErrorNotice(it, model::refresh, onChallenge) }
        if (state.loading) LinearProgressIndicator(Modifier.fillMaxWidth())
        PullToRefreshBox(isRefreshing = state.loading && state.refreshing && (state.user != null || state.wiki != null || state.pages.isNotEmpty()), onRefresh = model::refresh, modifier = Modifier.weight(1f)) {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (kind == DiscoveryKind.WIKIS) item {
                var query by rememberSaveable { mutableStateOf(lookup) }
                OutlinedTextField(query, { query = it }, label = { Text(stringResource(R.string.wiki_search)) }, modifier = Modifier.fillMaxWidth(), singleLine = true)
                Button(onClick = { model.search(query) }, modifier = Modifier.fillMaxWidth().padding(top = 8.dp).heightIn(min = 56.dp)) { Text(stringResource(R.string.nav_search)) }
            }
            if (kind == DiscoveryKind.TAG) {
                item { Text(lookup.replace('_', ' '), style = MaterialTheme.typography.titleLarge) }
                item {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Button(onClick = { onSearch(lookup) }) { Text(stringResource(R.string.nav_search)) }
                        if (originatingQuery != null && onChangeQuery != null) {
                            val expression = SearchExpression.parse(originatingQuery)
                            OutlinedButton(onClick = { onChangeQuery(expression.remove("-$lookup").add(lookup).toString()) }) { Text(stringResource(R.string.tags_include)) }
                            OutlinedButton(onClick = { onChangeQuery(expression.remove(lookup).add("-$lookup").toString()) }) { Text(stringResource(R.string.tags_exclude)) }
                            OutlinedButton(onClick = { onChangeQuery(expression.remove(lookup).remove("-$lookup").toString()) }) { Text(stringResource(R.string.tags_remove)) }
                        }
                    }
                }
                item {
                    val selected = saved.byExpression(lookup)?.type
                    val following = selected in setOf(SavedExpressionType.UPDATE, SavedExpressionType.NOTIFY)
                    val blocked = preferences?.blacklist?.lines()?.any { it.trim() == lookup } == true
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (!blocked) {
                            FilterChip(following, { model.save(lookup, SavedExpressionType.UPDATE) }, label = { Text(stringResource(if (following) R.string.tags_unfollow else R.string.tags_follow)) })
                            if (following) FilterChip(selected == SavedExpressionType.NOTIFY, { if (selected != SavedExpressionType.NOTIFY && android.os.Build.VERSION.SDK_INT >= 33) notificationPermission.launch(android.Manifest.permission.POST_NOTIFICATIONS); model.save(lookup, SavedExpressionType.NOTIFY) }, label = { Text(stringResource(if (selected == SavedExpressionType.NOTIFY) R.string.tags_mute else R.string.tags_notify)) })
                            FilterChip(selected == SavedExpressionType.BOOKMARK, { model.save(lookup, SavedExpressionType.BOOKMARK) }, label = { Text(stringResource(if (selected == SavedExpressionType.BOOKMARK) R.string.tags_unbookmark else R.string.tags_bookmark)) })
                        }
                        if (selected == null) FilterChip(blocked, { model.block(lookup, sync = true) }, enabled = preferences != null, label = { Text(stringResource(if (blocked) R.string.community_unblock else R.string.community_block)) })
                    }
                }
            }
            state.user?.let { user ->
                item {
                    Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        val avatar = state.avatar
                        if (avatar != null && rules != null && CommunityAvatars.shows(avatar, rules)) {
                            remoteMediaUrl(CommunityAvatars.url(user, avatar))?.let { AsyncImage(imageRequest(LocalContext.current, current, it), null,
                                modifier = Modifier.size(72.dp).clip(CircleShape), contentScale = ContentScale.Crop) }
                        }
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(user.name, style = MaterialTheme.typography.titleLarge)
                            Text(user.levelString, style = MaterialTheme.typography.labelLarge)
                            Text(stringResource(R.string.user_joined, displayDateTime(user.createdAt)), style = MaterialTheme.typography.bodySmall)
                        }
                    }
                }
                item { FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(onClick = { onSearch("user:${user.name}") }) { Text(stringResource(R.string.user_uploads)) }
                    OutlinedButton(onClick = { onSearch(SearchExpression(emptyList()).set("fav", user.name).toString()) }) { Text(stringResource(R.string.nav_favorites)) }
                    val blocked = blockedAuthor(preferences?.blacklist.orEmpty(), user.id)
                    OutlinedButton(onClick = { model.block("user:${user.id}") }, enabled = preferences != null) { Text(stringResource(if (blocked) R.string.community_unblock else R.string.community_block)) }
                    TextButton(onClick = { if (current.identity.isGuest) onSignIn() else onReport(ReportTarget("user", user.id)) }) { Text(stringResource(R.string.community_report)) }
                } }
                user.about?.takeIf(String::isNotBlank)?.let { body -> item { Text(stringResource(R.string.user_about), style = MaterialTheme.typography.titleMedium); PostDText(body, current, rules, onOpenLink) } }
                user.artInfo?.takeIf(String::isNotBlank)?.let { body -> item { Text(stringResource(R.string.user_art), style = MaterialTheme.typography.titleMedium); PostDText(body, current, rules, onOpenLink) } }
                item { CopyAndShare(user.id, current.identity.host + "/users/${user.id}") }
                ProfileStats.rows(user).forEach { stat -> item { ProfileStatRow(stat) } }
            }
            if (state.missingWiki) item { Text(stringResource(R.string.wiki_missing), color = MaterialTheme.colorScheme.onSurfaceVariant) }
            state.wiki?.let { wiki ->
                item {
                    if (kind != DiscoveryKind.TAG) TextButton(onClick = { onSearch(wiki.title) }, contentPadding = PaddingValues(0.dp)) { Text(wiki.title.replace('_', ' '), style = MaterialTheme.typography.titleLarge) }
                    if (wiki.locked) Text(stringResource(R.string.wiki_locked), style = MaterialTheme.typography.labelMedium)
                    PostDText(wiki.body, current, rules, onOpenLink)
                }
                item {
                    Text(stringResource(R.string.posts_created, displayDateTime(wiki.createdAt)), style = MaterialTheme.typography.bodySmall)
                    wiki.updatedAt?.let { Text(stringResource(R.string.posts_updated, displayDateTime(it)), style = MaterialTheme.typography.bodySmall) }
                    if (wiki.otherNames.isNotEmpty()) Text(stringResource(R.string.wiki_other_names, wiki.otherNames.joinToString(", ")))
                    CopyAndShare(wiki.id, current.identity.host + "/wiki_pages/${wiki.id}")
                }
            }
            items(state.pages, key = { it.id }) { wiki -> ListItem(content = { Text(wiki.title.replace('_', ' ')) }, supportingContent = { Text(displayDateTime(wiki.updatedAt ?: wiki.createdAt)) },
                modifier = Modifier.clickable { onOpenLink("/wiki_pages/${wiki.id}") }) }
            if (kind == DiscoveryKind.WIKIS && !state.end && !state.loading && state.error == null) item { OutlinedButton(model::more, Modifier.fillMaxWidth().heightIn(min = 56.dp)) { Text(stringResource(R.string.community_load_more)) } }
        }
        }
    }
}

@Composable
internal fun ProfileStatRow(stat: ProfileStat) {
    val value = when (val value = stat.value) {
        is ProfileValue.Count -> value.value.toString()
        is ProfileValue.Feedback -> stringResource(R.string.user_feedback_counts,
            appPluralStringResource(R.plurals.user_feedback_positive, value.positive, value.positive),
            appPluralStringResource(R.plurals.user_feedback_neutral, value.neutral, value.neutral),
            appPluralStringResource(R.plurals.user_feedback_negative, value.negative, value.negative))
        is ProfileValue.Labels -> value.labels.map { stringResource(it) }.joinToString(", ").replaceFirstChar { it.titlecase(java.util.Locale.ROOT) }
    }
    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Text(stringResource(stat.label), style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
        Text(value, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.End)
    }
}
