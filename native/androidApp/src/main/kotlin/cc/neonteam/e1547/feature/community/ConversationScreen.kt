package cc.neonteam.e1547.feature.community

import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivity
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import cc.neonteam.e1547.core.resources.appPluralStringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.api.NativeSession
import cc.neonteam.e1547.feature.posts.PostDText
import cc.neonteam.e1547.ui.navigation.*

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConversationScreen(identityId: String, kind: ConversationKind, id: Long?, onOpenLink: (String) -> Unit,
    onEditor: (MessageTarget) -> Unit, onReport: (ReportTarget) -> Unit, onSignIn: () -> Unit, onChallenge: () -> Unit, initialQuery: Map<String, String> = emptyMap()) {
    val activity = LocalActivity.current as ComponentActivity
    val model: ConversationViewModel = viewModel(key = "$identityId:conversation:$kind:$id", factory = activity.defaultViewModelProviderFactory)
    LaunchedEffect(model) { model.initialize(kind, id, initialQuery) }
    val state by model.state.collectAsStateWithLifecycle()
    val preferences by model.preferences.collectAsStateWithLifecycle()
    val profile by model.profile.collectAsStateWithLifecycle()
    val session by model.sessions.session.collectAsStateWithLifecycle()
    val current = session ?: return
    val avatars by model.avatars.collectAsStateWithLifecycle()
    val rules = remember(preferences?.blacklist) { preferences?.blacklist?.lines() }
    val visibleComments = state.comments.filter { preferences != null && !blockedAuthor(preferences?.blacklist.orEmpty(), it.creatorId) }
    val visibleReplies = state.replies.filter { preferences != null && !blockedAuthor(preferences?.blacklist.orEmpty(), it.creatorId) }
    val visibleTopics = state.topics.filter { state.filters.showTagEditing || it.categoryId != 2 }
    val mayReplyToLocked = (profile?.level ?: 0) >= 70
    val forum = kind in setOf(ConversationKind.TOPIC, ConversationKind.REPLY)
    val parent = when (kind) {
        ConversationKind.TOPIC, ConversationKind.REPLY -> state.topic?.id
        ConversationKind.COMMENTS -> id
        ConversationKind.COMMENT -> state.comments.firstOrNull()?.postId
        ConversationKind.TOPICS, ConversationKind.REPLIES -> null
    }
    Column(Modifier.fillMaxSize()) {
        if (kind !in setOf(ConversationKind.COMMENT, ConversationKind.REPLY)) ConversationFilterBar(kind, state.filters, model::filters)
        state.error?.let { ErrorNotice(it, model::refresh, onChallenge) }
        if (state.loading) LinearProgressIndicator(Modifier.fillMaxWidth())
        PullToRefreshBox(isRefreshing = state.loading && state.refreshing && (state.comments.isNotEmpty() || state.topics.isNotEmpty() || state.replies.isNotEmpty()), onRefresh = model::refresh, modifier = Modifier.weight(1f)) {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 12.dp)) {
            state.topic?.let { topic -> item(key = "topic") {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(topic.title, style = MaterialTheme.typography.titleLarge)
                    Text(stringResource(topicCategories.firstOrNull { it.first == topic.categoryId.toString() }?.second ?: R.string.forum_general), style = MaterialTheme.typography.labelLarge)
                    Text(appPluralStringResource(R.plurals.community_reply_count, topic.responseCount, topic.responseCount), style = MaterialTheme.typography.bodyMedium)
                    TextButton(onClick = { onOpenLink("/users/${topic.creatorId}") }) { Text(topic.creatorName) }
                    Text(displayDateTime(topic.createdAt), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    if (topic.sticky) Text(stringResource(R.string.forum_sticky), style = MaterialTheme.typography.labelMedium)
                    if (topic.locked) Text(stringResource(R.string.forum_locked_hint), color = MaterialTheme.colorScheme.onSurfaceVariant)
                    if (topic.hidden) Text(stringResource(R.string.community_hidden))
                    CopyAndShare(topic.id, current.identity.host + "/forum_topics/${topic.id}")
                }
                HorizontalDivider()
            } }
            items(visibleTopics, key = { "topic:${it.id}" }) { topic ->
                ListItem(content = { Text(topic.title, style = MaterialTheme.typography.titleMedium) }, supportingContent = {
                    Column {
                        Text(topic.creatorName + " · " + displayDateTime(topic.updatedAt ?: topic.createdAt), style = MaterialTheme.typography.bodySmall)
                        if (topic.locked || topic.sticky || topic.hidden) Text(listOfNotNull(
                            stringResource(R.string.forum_locked).takeIf { topic.locked }, stringResource(R.string.forum_sticky).takeIf { topic.sticky },
                            stringResource(R.string.community_hidden).takeIf { topic.hidden }).joinToString(" · "))
                    }
                }, trailingContent = { Text(topic.responseCount.toString()) }, modifier = Modifier.clickable { onOpenLink("/forum_topics/${topic.id}") })
                HorizontalDivider(Modifier.padding(horizontal = 16.dp))
            }
            items(visibleComments, key = { "comment:${it.id}" }) { comment ->
                CommunityMessage(comment.id, comment.body, comment.creatorName, comment.creatorId, comment.createdAt, comment.updatedAt,
                    comment.hidden, comment.warning, current, rules, onOpenLink, CommunityAvatars.resolve(comment.creatorId, avatars, rules)) {
                    MessageActions(comment.id, comment.creatorName.equals(current.identity.username, true) && !current.identity.isGuest,
                        current.identity.isGuest, false, "/comments/${comment.id}", current, onSignIn,
                        { onEditor(MessageTarget(false, comment.postId, quoteId = comment.id)) },
                        { onEditor(MessageTarget(false, comment.postId, editId = comment.id)) },
                        { onReport(ReportTarget("comment", comment.id)) }, voteContent = {
                            IconToggleButton(comment.vote == 1, { if (current.identity.isGuest) onSignIn() else model.vote(comment, 1) }, enabled = comment.id !in state.busyVotes) { AppIcon(R.drawable.ic_vote_up, stringResource(R.string.community_upvote)) }
                            Text(comment.score.toString(), style = MaterialTheme.typography.labelLarge)
                            IconToggleButton(comment.vote == -1, { if (current.identity.isGuest) onSignIn() else model.vote(comment, -1) }, enabled = comment.id !in state.busyVotes) { AppIcon(R.drawable.ic_vote_down, stringResource(R.string.community_downvote)) }
                        })
                    TextButton(onClick = { onOpenLink("/posts/${comment.postId}") }) { Text(stringResource(R.string.posts_post_title, comment.postId)) }
                }
            }
            items(visibleReplies, key = { "reply:${it.id}" }) { reply ->
                CommunityMessage(reply.id, reply.body, reply.creatorName, reply.creatorId, reply.createdAt, reply.updatedAt,
                    reply.hidden, reply.warning, current, rules, onOpenLink, CommunityAvatars.resolve(reply.creatorId, avatars, rules)) {
                    MessageActions(reply.id, reply.creatorName.equals(current.identity.username, true) && !current.identity.isGuest && (kind == ConversationKind.REPLIES || state.topic?.locked == false || mayReplyToLocked) && reply.warning.isNullOrBlank(),
                        current.identity.isGuest, kind != ConversationKind.REPLIES && state.topic?.locked != false && !mayReplyToLocked, "/forum_posts/${reply.id}", current, onSignIn,
                        { onEditor(MessageTarget(true, reply.topicId, quoteId = reply.id)) },
                        { onEditor(MessageTarget(true, reply.topicId, editId = reply.id)) },
                        { onReport(ReportTarget("forum", reply.id)) })
                    if (kind in setOf(ConversationKind.REPLY, ConversationKind.REPLIES)) TextButton(onClick = { onOpenLink("/forum_topics/${reply.topicId}") }) { Text(stringResource(R.string.forum_open_topic)) }
                }
            }
            if (!state.loading && preferences != null && visibleComments.isEmpty() && visibleTopics.isEmpty() && visibleReplies.isEmpty() && state.error == null) item {
                Text(stringResource(if (state.comments.isNotEmpty() || state.replies.isNotEmpty()) R.string.community_blocked_empty else R.string.community_empty), Modifier.padding(24.dp))
            }
            if (!state.end && !state.loading && state.error == null) item { OutlinedButton(model::more, Modifier.fillMaxWidth().padding(horizontal = 16.dp).heightIn(min = 56.dp)) { Text(stringResource(R.string.community_load_more)) } }
        }
        }
        if (parent != null && kind != ConversationKind.TOPICS) Surface {
            Button(onClick = { if (current.identity.isGuest) onSignIn() else onEditor(MessageTarget(forum, parent)) },
                enabled = !forum || state.topic?.locked == false || mayReplyToLocked,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp).heightIn(min = 56.dp)) {
                Text(stringResource(if (current.identity.isGuest) R.string.account_sign_in else if (forum) R.string.community_write_reply else R.string.community_write_comment), style = MaterialTheme.typography.titleMedium)
            }
        }
    }
}

@Composable
private fun CommunityMessage(id: Long, body: String, creator: String, creatorId: Long, createdAt: String, updatedAt: String?,
    hidden: Boolean, warning: String?, session: NativeSession, rules: List<String>?, onOpenLink: (String) -> Unit, avatar: AvatarState, actions: @Composable () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            TextButton(onClick = { onOpenLink("/users/$creatorId") }, contentPadding = PaddingValues(0.dp)) {
                UserAvatar(avatar, creator, session)
                Spacer(Modifier.width(8.dp))
                Text(creator, style = MaterialTheme.typography.titleMedium)
            }
            Text("#$id", style = MaterialTheme.typography.labelMedium)
        }
        Text(displayDateTime(createdAt), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        updatedAt?.takeIf { it != createdAt }?.let { Text(stringResource(R.string.community_edited, displayDateTime(it)), style = MaterialTheme.typography.bodySmall) }
        warning?.takeIf(String::isNotBlank)?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.labelLarge) }
        if (hidden) Text(stringResource(R.string.community_hidden), color = MaterialTheme.colorScheme.onSurfaceVariant)
        PostDText(body, session, rules, onOpenLink)
        actions()
    }
    HorizontalDivider(Modifier.padding(horizontal = 16.dp))
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun MessageActions(id: Long, owner: Boolean, guest: Boolean, locked: Boolean, path: String, session: NativeSession,
    signIn: () -> Unit, quote: () -> Unit, edit: () -> Unit, report: () -> Unit, voteContent: @Composable () -> Unit = {}) {
    var menu by remember { mutableStateOf(false) }
    val context = LocalContext.current
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
        voteContent()
        TextButton(onClick = { if (guest) signIn() else quote() }, enabled = !locked) { Text(stringResource(R.string.community_quote)) }
        Spacer(Modifier.weight(1f))
        Box {
            IconButton(onClick = { menu = true }) { AppIcon(R.drawable.ic_more, stringResource(R.string.community_actions)) }
            DropdownMenu(menu, { menu = false }) {
                if (owner) DropdownMenuItem(text = { Text(stringResource(R.string.action_edit)) }, onClick = { menu = false; edit() })
                DropdownMenuItem(text = { Text(stringResource(R.string.community_report)) }, onClick = { menu = false; if (guest) signIn() else report() })
                DropdownMenuItem(text = { Text(stringResource(R.string.community_copy_id)) }, onClick = { menu = false; copyText(context, id.toString()) })
                DropdownMenuItem(text = { Text(stringResource(R.string.community_share)) }, onClick = { menu = false; shareText(context, session.identity.host + path) })
            }
        }
    }
}

@Composable
private fun ConversationFilterBar(kind: ConversationKind, filters: ConversationFilters, onApply: (ConversationFilters) -> Unit) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    var draft by remember(filters) { mutableStateOf(filters) }
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
        OutlinedTextField(draft.text, { draft = draft.copy(text = it) }, label = { Text(stringResource(if (kind == ConversationKind.TOPICS) R.string.forum_title_search else R.string.community_body_search)) },
            modifier = Modifier.fillMaxWidth(), singleLine = true,
            leadingIcon = { IconButton(onClick = { expanded = !expanded; if (expanded) { focus.clearFocus(); keyboard?.hide() } }) { AppIcon(R.drawable.ic_filter, stringResource(R.string.posts_filters)) } })
        AnimatedVisibility(expanded, enter = expandVertically() + fadeIn(), exit = shrinkVertically() + fadeOut()) {
            Column(Modifier.heightIn(max = 350.dp).padding(top = 8.dp)) {
                LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    item { ChoiceField(R.string.community_order, draft.order,
                        listOf("" to R.string.community_default, "id_desc" to R.string.community_newest, "id_asc" to R.string.community_oldest), { draft = draft.copy(order = it) }) }
                    if (kind == ConversationKind.TOPICS) {
                        item { ChoiceField(R.string.community_category, draft.category?.toString().orEmpty(), topicCategories, { draft = draft.copy(category = it.toIntOrNull()) }) }
                        item { ChoiceField(R.string.forum_sticky, draft.sticky?.toString().orEmpty(), booleanChoices, { draft = draft.copy(sticky = it.toBooleanStrictOrNull()) }) }
                        item { ChoiceField(R.string.forum_locked, draft.locked?.toString().orEmpty(), booleanChoices, { draft = draft.copy(locked = it.toBooleanStrictOrNull()) }) }
                        item { ListItem(content = { Text(stringResource(R.string.forum_show_tag_editing)) }, trailingContent = { Switch(draft.showTagEditing, { draft = draft.copy(showTagEditing = it) }) }) }
                    } else {
                        item { OutlinedTextField(draft.creator, { draft = draft.copy(creator = it) }, label = { Text(stringResource(R.string.community_creator)) }, modifier = Modifier.fillMaxWidth(), singleLine = true) }
                        if (kind == ConversationKind.COMMENTS) {
                            item { OutlinedTextField(draft.postTags, { draft = draft.copy(postTags = it) }, label = { Text(stringResource(R.string.posts_tags)) }, modifier = Modifier.fillMaxWidth()) }
                            item { ListItem(content = { Text(stringResource(R.string.community_group_posts)) }, trailingContent = { Switch(draft.groupComments, { draft = draft.copy(groupComments = it) }) }) }
                        }
                    }
                }
            }
        }
        if (expanded || draft != filters) Button(onClick = { onApply(draft); expanded = false; focus.clearFocus(); keyboard?.hide() }, modifier = Modifier.fillMaxWidth().padding(top = 8.dp).heightIn(min = 56.dp)) { Text(stringResource(R.string.nav_search), style = MaterialTheme.typography.titleMedium) }
    }
}
private val booleanChoices = listOf("" to R.string.community_any, "true" to R.string.community_yes, "false" to R.string.community_no)
