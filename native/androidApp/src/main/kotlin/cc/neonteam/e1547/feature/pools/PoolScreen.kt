package cc.neonteam.e1547.feature.pools

import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivity
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.background
import androidx.compose.foundation.lazy.staggeredgrid.LazyVerticalStaggeredGrid
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridCells
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridItemSpan
import androidx.compose.foundation.lazy.staggeredgrid.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.sp
import cc.neonteam.e1547.core.api.NativeSession
import cc.neonteam.e1547.core.media.imageRequest
import cc.neonteam.e1547.core.media.remoteMediaUrl
import cc.neonteam.e1547.core.storage.PostLayout
import coil3.compose.AsyncImage
import e1547.api.ApiPool
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import cc.neonteam.e1547.core.resources.appPluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import cc.neonteam.e1547.R
import cc.neonteam.e1547.feature.markup.DTextView
import cc.neonteam.e1547.feature.posts.PostDText
import cc.neonteam.e1547.feature.posts.FilterChoice
import cc.neonteam.e1547.feature.posts.FilterDisclosureIcon
import cc.neonteam.e1547.ui.navigation.AppIcon
import cc.neonteam.e1547.ui.navigation.ErrorNotice
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

@Composable
fun PoolReaderScreen(identityId: String, poolId: Long, onChallenge: () -> Unit, content: @Composable () -> Unit) {
    val activity = LocalActivity.current as ComponentActivity
    val model: PoolsViewModel = viewModel(key = "$identityId:pool:$poolId", factory = activity.defaultViewModelProviderFactory)
    LaunchedEffect(model) { model.initialize(poolId) }
    val state by model.state.collectAsStateWithLifecycle()
    Column(Modifier.fillMaxSize()) {
        state.error?.let { ErrorNotice(it, model::load, onChallenge) }
        if (state.loading) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (state.pool != null) content()
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun PoolScreen(identityId: String, poolId: Long?, onOpen: (Long) -> Unit, onRead: (Long) -> Unit,
    onOpenLink: (String) -> Unit, onChallenge: () -> Unit, initialQuery: Map<String, String> = emptyMap()) {
    val activity = LocalActivity.current as ComponentActivity
    val queryKey = remember(initialQuery) { Json.encodeToString<Map<String, String>>(initialQuery.toSortedMap()) }
    val model: PoolsViewModel = viewModel(key = "$identityId:pool:$poolId:$queryKey", factory = activity.defaultViewModelProviderFactory)
    LaunchedEffect(model) { model.initialize(poolId, initialQuery) }
    val state by model.state.collectAsStateWithLifecycle()
    val session by model.sessions.session.collectAsStateWithLifecycle()
    val rules by model.rules.collectAsStateWithLifecycle()
    val query by model.query.collectAsStateWithLifecycle()
    val settings by model.settings.collectAsStateWithLifecycle()
    var filters by rememberSaveable { mutableStateOf(false) }
    var draft by rememberSaveable { mutableStateOf(hashMapOf<String, String>()) }
    LaunchedEffect(query) { draft = HashMap(query) }
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val requester = remember { FocusRequester() }
    fun submit() { focus.clearFocus(); keyboard?.hide(); model.search(draft); filters = false }
    fun toggleFilters() {
        filters = !filters
        if (filters) { focus.clearFocus(); keyboard?.hide() } else { requester.requestFocus(); keyboard?.show() }
    }
    fun update(key: String, value: String?) { draft = HashMap(draft).apply { if (value == null) remove("search[$key]") else put("search[$key]", value) } }
    Column(Modifier.fillMaxSize()) {
        state.error?.let { ErrorNotice(it, model::load, onChallenge) }
        if (state.loading) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (poolId == null) {
            OutlinedTextField(draft["search[name_matches]"].orEmpty(), { update("name_matches", it) }, label = { Text(stringResource(R.string.pool_search)) },
                leadingIcon = { IconButton(onClick = ::toggleFilters) { FilterDisclosureIcon(filters) } },
                trailingIcon = { IconButton(onClick = ::submit) { AppIcon(R.drawable.ic_search, stringResource(R.string.pool_search)) } },
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search), keyboardActions = KeyboardActions(onSearch = { submit() }),
                modifier = Modifier.fillMaxWidth().padding(16.dp).focusRequester(requester), singleLine = true)
            val effects = MaterialTheme.motionScheme.defaultEffectsSpec<Float>()
            AnimatedContent(filters, modifier = Modifier.weight(1f), transitionSpec = { fadeIn(effects) togetherWith fadeOut(effects) }, label = "pool_filters") { expanded ->
            if (expanded) Column(Modifier.fillMaxSize()) {
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedTextField(draft["search[description_matches]"].orEmpty(), { update("description_matches", it) }, label = { Text(stringResource(R.string.posts_description)) }, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(draft["search[creator_name]"].orEmpty(), { update("creator_name", it) }, label = { Text(stringResource(R.string.pool_creator)) }, modifier = Modifier.fillMaxWidth())
                FilterChoice(R.string.pool_active, draft["search[is_active]"], listOf(null to R.string.posts_any, "true" to R.string.posts_yes, "false" to R.string.posts_no)) { update("is_active", it) }
                FilterChoice(R.string.pool_category, draft["search[category]"], listOf(null to R.string.posts_all, "series" to R.string.pool_series, "collection" to R.string.pool_collection)) { update("category", it) }
                FilterChoice(R.string.posts_sort, draft["search[order]"], listOf(null to R.string.posts_default, "name" to R.string.pool_name, "created_at" to R.string.pool_created,
                    "updated_at" to R.string.pool_updated, "post_count" to R.string.pool_post_count)) { update("order", it) }
            }
                Button(onClick = ::submit, modifier = Modifier.fillMaxWidth().padding(16.dp).heightIn(min = 56.dp)) { Text(stringResource(R.string.pool_search), style = MaterialTheme.typography.titleMedium) }
            } else BoxWithConstraints(Modifier.fillMaxSize()) {
                val staggered = settings.postLayout == PostLayout.MASONRY
                LazyVerticalStaggeredGrid(StaggeredGridCells.Fixed(PoolCovers.columns(maxWidth.value, settings.tileSize)), Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(state.items, key = { it.id }) { pool ->
                        PoolCard(pool, PoolCovers.cover(pool, state.covers, rules), session, staggered, settings.tileSize * 2) { onOpen(pool.id) }
                    }
                    if (!state.end && state.error == null) item(span = StaggeredGridItemSpan.FullLine) { LaunchedEffect(state.page) { model.load() } }
                    if (state.items.isEmpty() && !state.loading) item(span = StaggeredGridItemSpan.FullLine) { Text(stringResource(R.string.pool_empty), Modifier.padding(24.dp)) }
                }
            }
            }
        } else state.pool?.let { pool ->
            LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                item { Text(pool.name.replace('_', ' '), style = MaterialTheme.typography.titleLarge) }
                item { Text(appPluralStringResource(R.plurals.pool_posts_count, pool.postCount, pool.postCount), style = MaterialTheme.typography.bodyMedium) }
                if (!pool.active) item { Text(stringResource(R.string.pool_inactive), color = MaterialTheme.colorScheme.onSurfaceVariant) }
                if (pool.description.isNotBlank()) item { session?.let { PostDText(pool.description, it, rules, onOpenLink) } }
            }
            Button(onClick = { onRead(pool.id) }, modifier = Modifier.fillMaxWidth().padding(20.dp).heightIn(min = 56.dp)) {
                Text(stringResource(R.string.pool_read), style = MaterialTheme.typography.titleMedium)
            }
        }
    }
}

/** The reference's compact pool card: a cover, a title of up to two lines and the post count. */
@Composable
private fun PoolCard(pool: ApiPool, cover: PoolCover, session: NativeSession?, staggered: Boolean, imageSize: Int, onClick: () -> Unit) {
    val shape = RoundedCornerShape(8.dp)
    Column(Modifier.padding(bottom = 14.dp).clip(shape).clickable(onClick = onClick), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Box(Modifier.fillMaxWidth().aspectRatio(if (staggered) PoolCovers.ratio(pool, cover) else 1f / PoolCovers.TILE_HEIGHT_FACTOR)
            .clip(shape).background(MaterialTheme.colorScheme.surfaceContainerHigh), contentAlignment = Alignment.Center) {
            when (cover) {
                PoolCover.Empty -> Unit
                PoolCover.Blocked -> Icon(painterResource(R.drawable.ic_block), stringResource(R.string.pool_cover_blocked), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                is PoolCover.Image -> {
                    val post = cover.post
                    val url = remoteMediaUrl(post.sampleUrl)?.takeIf { it.substringBefore('?').substringAfterLast('.').lowercase() in setOf("jpg", "jpeg", "png", "webp", "avif", "gif") }
                        ?: remoteMediaUrl(post.previewUrl)
                    if (session != null && url != null) {
                        val context = LocalContext.current
                        val width = with(LocalDensity.current) { imageSize.dp.roundToPx() }
                        val request = remember(context, session.generation, post.id, url, width) { imageRequest(context, session, url, width, fill = true) }
                        AsyncImage(request, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                    }
                }
            }
        }
        Column(Modifier.padding(horizontal = 2.dp)) {
            Text(pool.name.replace('_', ' '), maxLines = 2, minLines = if (staggered) 1 else 2, overflow = TextOverflow.Ellipsis,
                style = MaterialTheme.typography.bodyMedium.copy(fontSize = 14.sp, lineHeight = 20.sp))
            Text(appPluralStringResource(R.plurals.pool_posts_count, pool.postCount, pool.postCount),
                style = MaterialTheme.typography.bodySmall.copy(fontSize = 12.sp), color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
