package cc.neonteam.e1547.feature.posts

import androidx.activity.compose.BackHandler
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.isSecondaryPressed
import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import kotlin.math.roundToInt
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.staggeredgrid.LazyVerticalStaggeredGrid
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridCells
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridItemSpan
import androidx.compose.foundation.lazy.staggeredgrid.rememberLazyStaggeredGridState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import cc.neonteam.e1547.core.resources.appPluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.paging.LoadState
import androidx.paging.compose.LazyPagingItems
import androidx.paging.compose.collectAsLazyPagingItems
import androidx.paging.compose.itemKey
import cc.neonteam.e1547.AppError
import cc.neonteam.e1547.feature.tasks.resource
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.api.NativeSession
import cc.neonteam.e1547.core.media.imageRequest
import cc.neonteam.e1547.core.media.remoteMediaUrl
import cc.neonteam.e1547.core.storage.PostLayout
import cc.neonteam.e1547.toAppError
import cc.neonteam.e1547.ui.navigation.ErrorNotice
import cc.neonteam.e1547.ui.navigation.AppIcon
import cc.neonteam.e1547.ui.navigation.postHero
import coil3.compose.AsyncImage
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.foundation.combinedClickable
import cc.neonteam.e1547.feature.community.*
import cc.neonteam.e1547.feature.tags.TagCategory
import cc.neonteam.e1547.feature.tags.TagCategoryStripe
import e1547.api.ApiPost

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class, ExperimentalLayoutApi::class)
@Composable
fun PostsScreen(identityId: String, initialMode: String, initialQuery: String = "", onOpenPost: (Long) -> Unit,
    onChallenge: () -> Unit, modifier: Modifier = Modifier, onOpenLink: (String) -> Unit = {}, onSignIn: () -> Unit = {}, onReport: (ReportTarget) -> Unit = {}, onSearch: ((String) -> Unit)? = null,
    onPoolInfo: (() -> Unit)? = null) {
    val activity = LocalActivity.current as ComponentActivity
    var browseMode by rememberSaveable { mutableStateOf("home") }
    val selectedMode = if (initialMode == "home") browseMode else initialMode
    val model: PostsViewModel = viewModel(key = "$identityId:$selectedMode:$initialQuery", factory = activity.defaultViewModelProviderFactory)
    LaunchedEffect(model) { model.initialize(selectedMode, initialQuery) }
    val session by model.sessions.session.collectAsStateWithLifecycle()
    val mode by model.mode.collectAsStateWithLifecycle()
    val effectiveQuery by model.effectiveQuery.collectAsStateWithLifecycle()
    val settings by model.settings.collectAsStateWithLifecycle()
    val poolLayout by model.poolLayout.collectAsStateWithLifecycle()
    val displayLayout = if (initialMode == "pool") poolLayout else settings.postLayout
    val suggestions by model.suggestions.collectAsStateWithLifecycle()
    val hiddenSummary by model.hiddenPosts.collectAsStateWithLifecycle()
    val hidden = hiddenSummary.rules
    val visibility by model.visibility.collectAsStateWithLifecycle()
    val loaded by model.loaded.collectAsStateWithLifecycle()
    val visibleLoaded by model.visibleLoaded.collectAsStateWithLifecycle()
    val selection by model.selection.collectAsStateWithLifecycle()
    val taskError by model.taskError.collectAsStateWithLifecycle()
    BackHandler(selection.isNotEmpty()) { model.clearSelection() }
    cc.neonteam.e1547.ui.navigation.SelectionBackHandler(selection.isNotEmpty(), { model.selection.value.isNotEmpty() }, model::clearSelection)
    val posts = model.posts.collectAsLazyPagingItems()
    val mutations by model.mutations.state.collectAsStateWithLifecycle()
    val rules by model.rules.collectAsStateWithLifecycle()
    val draft = rememberTextFieldState(initialQuery)
    var searchFocused by remember { mutableStateOf(false) }
    var sheet by rememberSaveable { mutableStateOf<String?>(null) }
    var infoTag by rememberSaveable { mutableStateOf<String?>(null) }
    var expanded by rememberSaveable { mutableStateOf(false) }
    var requestedFocus by rememberSaveable { mutableStateOf(false) }
    val requester = remember { FocusRequester() }
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val resultsState = rememberSaveableStateHolder()
    fun setDraft(text: String, selection: TextRange = TextRange(text.length)) {
        draft.edit { replace(0, length, text); this.selection = selection }
    }
    LaunchedEffect(draft, expanded, searchFocused) {
        if (!expanded && searchFocused) snapshotFlow { draft.text.toString() to draft.selection.end }
            .collect { (text, cursor) -> model.autocomplete(text, cursor) }
        else model.autocomplete("", 0)
    }
    fun applySearch(text: String) { if (initialMode == "timeline") onSearch?.invoke(text) else model.search(text) }
    LaunchedEffect(initialMode) {
        if (initialMode == "search" && initialQuery.isBlank() && !requestedFocus) { requestedFocus = true; requester.requestFocus(); keyboard?.show() }
    }
    fun submit() { val text = draft.text.toString(); expanded = false; focus.clearFocus(); keyboard?.hide(); applySearch(text) }
    fun toggleFilters() {
        expanded = !expanded
        if (expanded) { focus.clearFocus(); keyboard?.hide(); model.autocomplete("", 0) }
        else { requester.requestFocus(); keyboard?.show() }
    }
    val uploads = if (initialMode == "search") SearchTitle.of(effectiveQuery, session?.identity?.username.orEmpty()) as? SearchTitle.Uploads else null
    cc.neonteam.e1547.ui.navigation.EntryTitle(uploads?.let { title ->
        title.name?.let { stringResource(R.string.posts_user_uploads, it) } ?: stringResource(R.string.user_uploads)
    })
    fun open(post: ApiPost) { if (selection.isNotEmpty()) model.toggleSelection(post.id) else { model.openPost(post.id); onOpenPost(post.id) } }
    val refreshNote by model.refreshNote.collectAsStateWithLifecycle()
    fun refresh() { model.refreshRequested(); posts.refresh() }
    Column(modifier.fillMaxSize()) {
        if (selection.isNotEmpty()) Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(model::clearSelection) { AppIcon(R.drawable.ic_back, stringResource(R.string.tasks_selection_clear)) }
            Text(stringResource(R.string.tasks_selection_count, selection.size), modifier = Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
            TextButton(model::toggleSelectAll, enabled = visibleLoaded.isNotEmpty()) {
                Text(stringResource(if (cc.neonteam.e1547.core.selection.allAvailableSelected(visibleLoaded.map { it.id }, selection)) R.string.action_deselect_all else R.string.tasks_select_all))
            }
        }
        taskError?.let { Text(stringResource(it.resource()), color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(16.dp)) }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            if (initialMode == "home") SecondaryTabRow(selectedTabIndex = if (browseMode == "hot") 1 else 0, modifier = Modifier.weight(1f)) {
                Tab(selected = browseMode != "hot", onClick = { browseMode = "home" }, text = { Text(stringResource(R.string.nav_home)) })
                Tab(selected = browseMode == "hot", onClick = { browseMode = "hot" }, text = { Text(stringResource(R.string.nav_hot)) })
            } else if (initialMode == "search") OutlinedTextField(state = draft,
                label = { Text(stringResource(R.string.browse_search_hint)) }, lineLimits = TextFieldLineLimits.SingleLine,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search), onKeyboardAction = { submit() },
                leadingIcon = { IconButton(onClick = ::toggleFilters) {
                    FilterDisclosureIcon(expanded)
                } },
                trailingIcon = {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        IconButton(onClick = ::submit) { AppIcon(R.drawable.ic_search, stringResource(R.string.posts_search)) }
                        PostTools(onSelect = { sheet = it }, hiddenCount = hiddenSummary.count, hasTags = loaded.isNotEmpty())
                    }
                },
                modifier = Modifier.weight(1f).padding(start = 8.dp, end = 8.dp, bottom = 4.dp).focusRequester(requester).onFocusChanged { searchFocused = it.isFocused })
            else Spacer(Modifier.weight(1f))
            if (initialMode !in setOf("search", "timeline")) IconButton(onClick = { sheet = "filters" }) { AppIcon(R.drawable.ic_filter, stringResource(R.string.posts_filters)) }
            if (initialMode != "search") PostTools(onSelect = { sheet = it }, hiddenCount = hiddenSummary.count, hasTags = loaded.isNotEmpty(), allowLayout = initialMode != "timeline")
        }
        if (initialMode == "pool") {
            val ordered = SearchExpression.parse(effectiveQuery)["order"] in listOf(null, "pool")
            FlowRow(Modifier.fillMaxWidth().padding(horizontal = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FilterChip(selected = ordered, onClick = { applySearch(SearchExpression.parse(effectiveQuery).set("order", if (ordered) "new" else "pool").toString()) },
                    label = { Text(stringResource(R.string.pool_order)) })
                FilterChip(selected = displayLayout == PostLayout.COMIC, onClick = { model.layout(if (displayLayout == PostLayout.COMIC) PostLayout.SQUARE else PostLayout.COMIC) },
                    label = { Text(stringResource(R.string.pool_comic)) })
                onPoolInfo?.let { TextButton(onClick = it) { Text(stringResource(R.string.pool_info)) } }
            }
        }
        if (initialMode == "favorites") {
            val addedOrder = SearchExpression.parse(effectiveQuery)["order"] in listOf(null, "fav")
            ListItem(content = { Text(stringResource(R.string.favorites_order)) },
                supportingContent = { Text(stringResource(if (addedOrder) R.string.favorites_added_order else R.string.favorites_post_order)) },
                trailingContent = { Switch(addedOrder, { enabled -> applySearch(SearchExpression.parse(effectiveQuery).set("order", if (enabled) null else "new").toString()) }) })
        }
        if (initialMode == "search" && !expanded) suggestions.forEach { tag ->
            // Metatag suggestions have no count and no tag page to open.
            val count = tag.count
            val prefix = SearchCompletion.token(draft.text.toString(), draft.selection.end).prefix
            ListItem(leadingContent = { TagCategoryStripe(TagCategory.byId(tag.category)) }, content = { Text(prefix + tag.name) },
                trailingContent = count?.let { { Text(it.toString()) } }, modifier = Modifier.combinedClickable(onLongClick = if (count == null) null else { {
                focus.clearFocus(); keyboard?.hide(); infoTag = tag.name
            } }, onLongClickLabel = if (count == null) null else stringResource(R.string.tags_info), onClick = {
                val replacement = SearchCompletion.replace(draft.text.toString(), draft.selection.end, tag.name, tag.complete)
                setDraft(replacement.first, TextRange(replacement.second))
                model.autocomplete("", 0)
            }))
        }
        val active = session
        val effects = MaterialTheme.motionScheme.defaultEffectsSpec<Float>()
        val movement = MaterialTheme.motionScheme.defaultSpatialSpec<IntOffset>()
        val travel = with(LocalDensity.current) { 24.dp.roundToPx() }
        AnimatedContent(targetState = initialMode == "search" && expanded, modifier = Modifier.weight(1f), label = "search_filters",
            transitionSpec = {
                (fadeIn(effects) + slideInVertically(movement) { if (targetState) -travel else travel }) togetherWith
                    (fadeOut(effects) + slideOutVertically(movement) { if (targetState) travel else -travel })
            }) { showFilters ->
            if (showFilters) Column(Modifier.fillMaxSize()) {
                StructuredFilters(draft.text.toString(), { text -> setDraft(text,
                    TextRange(draft.selection.start.coerceAtMost(text.length), draft.selection.end.coerceAtMost(text.length))) }, Modifier.weight(1f))
                Button(onClick = ::submit, modifier = Modifier.fillMaxWidth().padding(16.dp).heightIn(min = 56.dp)) {
                    Text(stringResource(R.string.posts_search), style = MaterialTheme.typography.titleMedium)
                }
            } else if (active != null) resultsState.SaveableStateProvider("$selectedMode:$effectiveQuery") {
                PullToRefreshBox(isRefreshing = posts.loadState.refresh is LoadState.Loading && posts.itemCount > 0,
                    onRefresh = ::refresh, modifier = Modifier.fillMaxSize()) {
                    when {
                        posts.itemCount == 0 && posts.loadState.refresh is LoadState.Loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
                        posts.itemCount == 0 && posts.loadState.refresh is LoadState.Error -> LoadError(posts.loadState.refresh, posts::retry, onChallenge)
                        posts.itemCount == 0 -> Box(Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                            Text(stringResource(if (hidden.isEmpty()) R.string.posts_empty else R.string.posts_all_hidden))
                        }
                        else -> PostList(posts, active, if (initialMode == "timeline") PostLayout.TIMELINE else displayLayout, settings.tileSize, settings.showPostInfo, ::open, onChallenge,
                            rules, mutations, onSignIn, { model.mutations.favorite(it, settings.upvoteFavorites) }, model.mutations::vote, onOpenLink, selection.toSet(), model::toggleSelection, ::refresh)
                    }
                    RefreshNoteBanner(refreshNote, Modifier.align(Alignment.TopCenter))
                }
            }
        }
        if (selection.isNotEmpty()) Surface(color = MaterialTheme.colorScheme.surfaceContainer) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedButton({ model.enqueueSelection(true) }, modifier = Modifier.weight(1f).heightIn(min = 56.dp)) { Text(stringResource(R.string.tasks_download_short), style = MaterialTheme.typography.titleMedium) }
                Button({ if (session?.identity?.isGuest != false) onSignIn() else model.enqueueSelection(false) }, modifier = Modifier.weight(1f).heightIn(min = 56.dp)) {
                    Text(stringResource(if (visibleLoaded.filter { it.id in selection }.all { it.favorited }) R.string.tasks_unfavorite else R.string.tasks_favorite), style = MaterialTheme.typography.titleMedium)
                }
            }
        }
    }
    if (sheet != null) ModalBottomSheet(onDismissRequest = { sheet = null }) {
        when (sheet) {
            "filters" -> SearchFilters(query = if (initialMode == "search") draft.text.toString() else effectiveQuery, onApply = {
                setDraft(it); applySearch(it); sheet = null
            })
            "layout" -> Column(Modifier.padding(horizontal = 16.dp).navigationBarsPadding()) {
                Text(stringResource(R.string.posts_layout), style = MaterialTheme.typography.titleLarge)
                PostLayout.entries.forEach { layout -> ListItem(content = { Text(layoutName(layout)) }, leadingContent = { RadioButton(displayLayout == layout, null) },
                    modifier = Modifier.clickable { model.layout(layout) }) }
                Text(stringResource(R.string.posts_tile_size))
                val slider = rememberSliderState(settings.tileSize.toFloat().coerceIn(100f, 400f), 5, 100f..400f)
                Slider(state = slider, onValueChange = { slider.value = it }, onValueChangeFinished = { model.tileSize(slider.value.toInt()) })
                ListItem(content = { Text(stringResource(R.string.posts_info)) }, trailingContent = { Switch(settings.showPostInfo, model::showPostInfo) })
            }
            "blacklist" -> LazyColumn(Modifier.navigationBarsPadding()) {
                item { ListItem(content = { Text(stringResource(R.string.posts_filter_enabled)) }, trailingContent = { Switch(visibility.enabled, model::setFiltering) }) }
                hidden.forEach { (rule, count) -> item(key = "blocked:$rule") { ListItem(content = { Text(rule) }, supportingContent = { Text(count.toString()) },
                    trailingContent = { Checkbox(false, { model.allowRule(rule) }) },
                    modifier = Modifier.clickable(onClickLabel = stringResource(R.string.posts_allow_rule, rule)) { model.allowRule(rule) }) } }
                visibility.allowedRules.forEach { rule -> item(key = "allowed:$rule") { ListItem(content = { Text(rule) },
                    supportingContent = { Text(stringResource(R.string.posts_temporarily_allowed)) }, trailingContent = { Checkbox(true, { model.allowRule(rule, false) }) }) } }
                if (visibility.allowedPosts.isNotEmpty() || visibility.allowedRules.isNotEmpty()) item {
                    TextButton(onClick = model::resetExceptions, modifier = Modifier.padding(16.dp)) { Text(stringResource(R.string.posts_reset_exceptions)) }
                }
            }
            "tags" -> {
                val tags = loaded.flatMap { it.tags.values.flatten() }.groupingBy { it }.eachCount().entries.sortedByDescending { it.value }
                val categories = loaded.flatMap { post -> post.tags.flatMap { (category, names) -> names.map { it to category } } }.toMap()
                LazyColumn(Modifier.navigationBarsPadding()) {
                    item { Text(stringResource(R.string.posts_loaded_tags), Modifier.padding(16.dp), style = MaterialTheme.typography.titleLarge) }
                    items(tags.size, key = { tags[it].key }) { index ->
                        val tag = tags[index]
                        ListItem(leadingContent = { TagCategoryStripe(categories[tag.key]?.let(TagCategory::byName)) }, content = { Text(tag.key) },
                            trailingContent = { Text(tag.value.toString()) }, modifier = Modifier.combinedClickable(onLongClick = {
                            sheet = null; infoTag = tag.key
                        }, onLongClickLabel = stringResource(R.string.tags_info), onClick = {
                            applySearch(SearchExpression.parse(effectiveQuery).add(tag.key).toString()); sheet = null
                        }))
                    }
                }
            }
        }
    }
    infoTag?.let { tag -> ModalBottomSheet(onDismissRequest = { infoTag = null }) {
        Box(Modifier.fillMaxHeight(0.9f)) {
            fun apply(text: String) { setDraft(text); applySearch(text); infoTag = null }
            DiscoveryScreen(identityId, DiscoveryKind.TAG, tag, onOpenLink, ::apply, onReport, onSignIn, onChallenge,
                originatingQuery = if (initialMode == "search") draft.text.toString() else effectiveQuery, onChangeQuery = ::apply)
        }
    } }
}

@Composable private fun layoutName(layout: PostLayout) = stringResource(when (layout) {
    PostLayout.SQUARE -> R.string.posts_square; PostLayout.MASONRY -> R.string.posts_masonry; PostLayout.COMIC -> R.string.posts_comic; PostLayout.TIMELINE -> R.string.posts_timeline
})

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PostList(posts: LazyPagingItems<ApiPost>, session: NativeSession, layout: PostLayout, tileSize: Int, info: Boolean,
    onPost: (ApiPost) -> Unit, onChallenge: () -> Unit, rules: List<String>?, mutations: PostMutationState, onSignIn: () -> Unit,
    favorite: (ApiPost) -> Unit, vote: (ApiPost, Int) -> Unit, onOpenLink: (String) -> Unit, selection: Set<Long>, onSelect: (Long) -> Unit, onRefresh: () -> Unit) {
    PullToRefreshBox(isRefreshing = posts.loadState.refresh is LoadState.Loading && posts.itemCount > 0, onRefresh = onRefresh, modifier = Modifier.fillMaxSize()) {
    BoxWithConstraints {
    val columns = (maxWidth.value / tileSize).roundToInt().coerceAtLeast(1)
    when (layout) {
        PostLayout.SQUARE -> LazyVerticalGrid(columns = GridCells.Fixed(columns), state = rememberLazyGridState(),
            contentPadding = PaddingValues(8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(posts.itemCount, key = posts.itemKey { it.id }) { index -> posts[index]?.let { PostTile(it, session, true, info, tileSize, onPost, selected = it.id in selection, onSelect = { onSelect(it.id) }) } }
            item(span = { GridItemSpan(maxLineSpan) }) { AppendState(posts, onChallenge) }
        }
        PostLayout.MASONRY -> LazyVerticalStaggeredGrid(columns = StaggeredGridCells.Fixed(columns), state = rememberLazyStaggeredGridState(),
            contentPadding = PaddingValues(8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalItemSpacing = 8.dp) {
            items(posts.itemCount, key = posts.itemKey { it.id }) { index -> posts[index]?.let { PostTile(it, session, false, info, tileSize, onPost, selected = it.id in selection, onSelect = { onSelect(it.id) }) } }
            item(span = StaggeredGridItemSpan.FullLine) { AppendState(posts, onChallenge) }
        }
        PostLayout.COMIC, PostLayout.TIMELINE -> LazyColumn(state = rememberLazyListState(), contentPadding = PaddingValues(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(posts.itemCount, key = posts.itemKey { it.id }) { index -> posts[index]?.let { post ->
                if (layout == PostLayout.COMIC) PostTile(post, session, false, info, null, onPost, selected = post.id in selection, onSelect = { onSelect(post.id) })
                else {
                    val context = LocalContext.current
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Row(Modifier.fillMaxWidth().clickable { onPost(post) }.padding(horizontal = 8.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text(post.tags["artist"]?.joinToString(", ")?.takeIf(String::isNotBlank) ?: stringResource(R.string.follow_unknown_artist), style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
                            Text(cc.neonteam.e1547.ui.navigation.displayDateTime(post.createdAt), style = MaterialTheme.typography.labelSmall)
                        }
                        if (post.description.isNotBlank()) PostDText(post.description.take(200), session, rules, onOpenLink, Modifier.padding(horizontal = 8.dp))
                        PostTile(post, session, false, false, 800, onPost, Modifier.fillMaxWidth().heightIn(max = 400.dp), minimumRatio = 0.9f, selected = post.id in selection, onSelect = { onSelect(post.id) })
                        if (selection.isEmpty()) PostActions(post, post.id in mutations.busy, session.identity.isGuest, onSignIn, { favorite(post) }, { vote(post, it) })
                        mutations.errors[post.id]?.let { ErrorNotice(it, { onPost(post) }, onChallenge) }
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            TextButton(onClick = { onOpenLink("/comments?search[post_id]=${post.id}") }) { Text(stringResource(R.string.posts_comments, post.commentCount)) }
                            TextButton(onClick = { shareText(context, "${session.identity.host}/posts/${post.id}") }) { Text(stringResource(R.string.community_share)) }
                        }
                        HorizontalDivider()
                    }
                }
            } }
            item { AppendState(posts, onChallenge) }
        }
    }
    }
    }
}

/** The sample a tile shows when it is a still image; the post page uses it as its placeholder. */
internal fun postSampleImage(post: ApiPost): String? = remoteMediaUrl(post.sampleUrl)?.takeIf {
    it.substringBefore('?').substringAfterLast('.').lowercase() in setOf("jpg", "jpeg", "png", "webp", "avif", "gif")
}

@Composable
private fun PostTile(post: ApiPost, session: NativeSession, square: Boolean, info: Boolean, size: Int?, onPost: (ApiPost) -> Unit, modifier: Modifier = Modifier, minimumRatio: Float = 0f, selected: Boolean = false, onSelect: () -> Unit) {
    val context = LocalContext.current
    val density = LocalDensity.current
    val sample = postSampleImage(post)
    val url = if (size == null) sample ?: remoteMediaUrl(post.fileUrl) ?: remoteMediaUrl(post.previewUrl)
        else sample ?: remoteMediaUrl(post.previewUrl)
    val request = remember(context, session.generation, post.id, url, size, density) { imageRequest(context, session, url, size?.let { with(density) { it.dp.roundToPx() } }, fill = square) }
    val ratio = if (square || post.width <= 0 || post.height <= 0) 1f else (post.width.toFloat() / post.height).coerceAtLeast(minimumRatio)
    Column(modifier.semantics { this.selected = selected }.combinedClickable(onClick = { onPost(post) }, onLongClick = onSelect,
        onLongClickLabel = stringResource(R.string.tasks_select)).pointerInput(onSelect) {
            awaitPointerEventScope { while (true) { val event = awaitPointerEvent(); if (event.type == PointerEventType.Press && event.buttons.isSecondaryPressed) { onSelect(); event.changes.forEach { it.consume() } } } }
        }) {
        Box {
        Surface(shape = RoundedCornerShape(8.dp), color = MaterialTheme.colorScheme.surfaceContainerHigh) {
            val fileState = PostFileState.of(post, session.identity.isGuest)
            if (url == null || fileState != null) Box(Modifier.fillMaxWidth().aspectRatio(ratio), contentAlignment = Alignment.Center) {
                PostFileIcon(fileState ?: if (session.identity.isGuest) PostFileState.LOCKED else PostFileState.HIDDEN)
            } else AsyncImage(request, stringResource(R.string.posts_open, post.id), contentScale = if (square) ContentScale.Crop else ContentScale.Fit,
                modifier = postHero(post.id).fillMaxWidth().aspectRatio(ratio).clip(RoundedCornerShape(8.dp)))
        }
        if (selected) Surface(Modifier.align(Alignment.TopEnd).padding(8.dp), shape = RoundedCornerShape(50), color = MaterialTheme.colorScheme.primary) {
            AppIcon(R.drawable.ic_check, modifier = Modifier.padding(8.dp))
        }
        }
        if (info) Text(stringResource(R.string.posts_count_score, post.score, post.favoriteCount), style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
    }
}
/** The reference's dimmed state icon; its description keeps the state readable to accessibility services. */
@Composable private fun PostFileIcon(state: PostFileState) {
    CompositionLocalProvider(LocalContentColor provides MaterialTheme.colorScheme.onSurfaceVariant) {
        AppIcon(when (state) {
            PostFileState.DELETED -> R.drawable.ic_delete
            PostFileState.LOCKED -> R.drawable.ic_lock
            PostFileState.HIDDEN -> R.drawable.ic_hide_image
            PostFileState.UNSUPPORTED -> R.drawable.ic_open_in_new
        }, stringResource(when (state) {
            PostFileState.DELETED -> R.string.posts_deleted
            PostFileState.LOCKED -> R.string.posts_locked
            PostFileState.HIDDEN -> R.string.posts_unavailable
            PostFileState.UNSUPPORTED -> R.string.posts_unsupported
        }))
    }
}
@Composable private fun RefreshNoteBanner(note: RefreshNote?, modifier: Modifier = Modifier) {
    val effects = MaterialTheme.motionScheme.defaultEffectsSpec<Float>()
    AnimatedContent(note, modifier.padding(top = 16.dp), transitionSpec = { fadeIn(effects) togetherWith fadeOut(effects) }, label = "refresh_note") { shown ->
        if (shown != null) Surface(shape = RoundedCornerShape(50), color = MaterialTheme.colorScheme.surfaceContainerHigh, shadowElevation = 3.dp) {
            Text(stringResource(when (shown) { RefreshNote.UP_TO_DATE -> R.string.posts_refresh_up_to_date; RefreshNote.FAILED -> R.string.posts_refresh_failed }),
                Modifier.padding(horizontal = 16.dp, vertical = 8.dp), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
@Composable private fun AppendState(posts: LazyPagingItems<ApiPost>, onChallenge: () -> Unit) {
    when (val append = posts.loadState.append) {
        is LoadState.Loading -> Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(Modifier.size(24.dp)) }
        is LoadState.Error -> LoadError(append, posts::retry, onChallenge)
        else -> Unit
    }
}
@Composable private fun LoadError(state: LoadState, retry: () -> Unit, challenge: () -> Unit) {
    val error = ((state as? LoadState.Error)?.error as? ApiRequestException)?.failure?.toAppError() ?: AppError.NETWORK
    ErrorNotice(error, retry, challenge)
}

@Composable
private fun PostTools(onSelect: (String) -> Unit, hiddenCount: Int, hasTags: Boolean, allowLayout: Boolean = true) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { expanded = true }) { AppIcon(R.drawable.ic_more, stringResource(R.string.posts_options)) }
        DropdownMenu(expanded, { expanded = false }) {
            if (allowLayout) DropdownMenuItem(text = { Text(stringResource(R.string.posts_layout)) }, onClick = { expanded = false; onSelect("layout") })
            DropdownMenuItem(text = { Text(stringResource(R.string.posts_loaded_tags)) }, enabled = hasTags, onClick = { expanded = false; onSelect("tags") })
            DropdownMenuItem(text = { Text(if (hiddenCount == 0) stringResource(R.string.posts_blacklist) else appPluralStringResource(R.plurals.posts_hidden_count, hiddenCount, hiddenCount)) },
                onClick = { expanded = false; onSelect("blacklist") })
        }
    }
}
