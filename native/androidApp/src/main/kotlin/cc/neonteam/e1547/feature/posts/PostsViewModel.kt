package cc.neonteam.e1547.feature.posts

import cc.neonteam.e1547.feature.follows.*
import cc.neonteam.e1547.feature.history.HistoryRepository
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.paging.Pager
import androidx.paging.PagingConfig
import androidx.paging.PagingData
import androidx.paging.cachedIn
import androidx.paging.filter
import androidx.paging.map
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.identity.IdentityRepository
import cc.neonteam.e1547.core.logs.AppLog
import cc.neonteam.e1547.core.logs.DiagnosticLevel
import cc.neonteam.e1547.core.storage.GlobalPreferences
import cc.neonteam.e1547.core.storage.GlobalSettings
import cc.neonteam.e1547.core.storage.PostLayout
import cc.neonteam.e1547.core.selection.toggleAvailableSelection
import dagger.hilt.android.lifecycle.HiltViewModel
import e1547.api.ApiPost
import javax.inject.Inject
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonPrimitive

data class HiddenPosts(val rules: Map<String, Int> = emptyMap(), val count: Int = 0)

private data class QueryContext(val session: NativeSession, val query: String, val pageSize: Int, val rules: List<String>, val favorites: Boolean, val timeline: List<List<String>>? = null)

@OptIn(ExperimentalCoroutinesApi::class)
@HiltViewModel
class PostsViewModel @Inject constructor(
    val sessions: ApiSessionProvider,
    private val identities: IdentityRepository,
    private val repository: PostsRepository,
    private val globals: GlobalPreferences,
    private val savedState: SavedStateHandle,
    private val follows: FollowRepository,
    private val history: HistoryRepository,
    val mutations: PostMutations,
    private val tasks: cc.neonteam.e1547.feature.tasks.TaskRepository,
) : ViewModel() {
    val query = savedState.getStateFlow("query", "")
    val mode = savedState.getStateFlow("mode", "home")
    private val mutableVisibility = MutableStateFlow(VisibilityOptions())
    val visibility = mutableVisibility.asStateFlow()
    private val mutableLoaded = MutableStateFlow<List<ApiPost>>(emptyList())
    val loaded = mutableLoaded.asStateFlow()
    val selection = savedState.getStateFlow<List<Long>>("selection", emptyList())
    val taskError = tasks.error
    private val mutableSuggestions = MutableStateFlow<List<TagSuggestion>>(emptyList())
    val suggestions = mutableSuggestions.asStateFlow()
    private var suggestionJob: Job? = null
    /** Ids of the current search's raw first page, compared across a pulled refresh. */
    @Volatile var firstPage: List<Long>? = null
        private set
    private val sourceGeneration = java.util.concurrent.atomic.AtomicInteger()
    private var pendingRefresh: PendingRefresh? = null
    private var refreshNoteJob: Job? = null
    private val mutableRefreshNote = MutableStateFlow<RefreshNote?>(null)
    val refreshNote = mutableRefreshNote.asStateFlow()
    private var visibilityIdentity: String? = null
    private val sourceId = java.util.UUID.randomUUID().toString()
    private var pager: Pager<Int, ApiPost>? = null
    private val catalogLoad = MutableStateFlow(CatalogLoad())
    val settings = globals.settings.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), GlobalSettings())
    val poolLayout = savedState.getStateFlow("poolLayout", PostLayout.COMIC)

    private val context = combine(sessions.session, query, mode) { session, query, mode -> Triple(session, query, mode) }
        .flatMapLatest { (session, query, mode) ->
            if (session == null) flowOf(null)
            else combine(identities.preferences(session.identity.id), follows.observe(session.identity.id)) { preferences, records ->
                QueryContext(session, when (mode) {
                    "home" -> preferences?.homeTags.orEmpty()
                    "hot" -> query
                    "favorites" -> SearchExpression.parse(query).set("fav", session.identity.username).toString()
                    else -> query
                }, preferences?.perPage?.takeIf { it > 0 } ?: 80, preferences?.blacklist?.lines().orEmpty(), mode == "favorites", if (mode == "timeline") FollowRules.timelineGroups(records) else null)
            }
        }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    val rules = context.map { it?.rules }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    val effectiveQuery = context.map { it?.query.orEmpty() }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), "")

    private val raw = context.distinctUntilChanged { old, new ->
        old?.session?.generation == new?.session?.generation && old?.query == new?.query && old?.pageSize == new?.pageSize && old?.timeline == new?.timeline
    }.flatMapLatest { current ->
        catalogLoad.value = CatalogLoad(loading = current != null)
        mutableLoaded.value = emptyList()
        firstPage = null
        pendingRefresh = null
        refreshNoteJob?.cancel()
        mutableRefreshNote.value = null
        mutableSuggestions.value = emptyList()
        if (visibilityIdentity != current?.session?.identity?.id) {
            visibilityIdentity = current?.session?.identity?.id
            mutableVisibility.value = VisibilityOptions()
        }
        if (current == null) flowOf(PagingData.empty())
        else Pager(PagingConfig(pageSize = current.pageSize, initialLoadSize = current.pageSize,
            prefetchDistance = maxOf(1, current.pageSize / 4), enablePlaceholders = false)) {
            val generation = sourceGeneration.incrementAndGet()
            PostPagingSource(current.session, sessions, current.query, current.pageSize, onPage = { page, posts ->
                if (sessions.isCurrent(current.session) && context.value?.query == current.query) {
                    if (page == 1) firstPage = posts.map { it.id }
                    mutableLoaded.update { existing -> if (page == 1) posts else (existing + posts).distinctBy { it.id } }
                }
                if (sessions.isCurrent(current.session) && context.value?.query == current.query && current.timeline == null) {
                    viewModelScope.launch {
                        val parsed = SearchExpression.parse(current.query)
                        val expression = if (parsed["pool"]?.toLongOrNull() != null && parsed.set("pool", null).set("order", null).nodes.isEmpty()) "pool:${parsed["pool"]}" else current.query
                        follows.visit(current.session.identity.id, expression, posts)
                    }
                    if (page == 1) history.search(current.session.identity, current.query, posts)
                }
            }, onLoad = { if (sessions.isCurrent(current.session) && context.value?.query == current.query) catalogLoad.value = it },
                repository = repository, favoriteOrder = SearchExpression.parse(current.query).let { expression ->
                    current.session.identity.username.isNotEmpty() && expression["fav"] == current.session.identity.username &&
                        expression["order"] in listOf(null, "fav") && expression.set("fav", null).set("order", null).nodes.isEmpty()
                }, timelineGroups = current.timeline, orderedPoolId = SearchExpression.parse(current.query).let { expression ->
                    expression["pool"]?.toLongOrNull()?.takeIf { expression["order"] in listOf(null, "pool") && expression.set("pool", null).set("order", null).nodes.isEmpty() }
                }, onFirstPage = { failed -> viewModelScope.launch { firstPageSettled(current.query, generation, failed) } })
        }.also { pager = it }.flow
    }.cachedIn(viewModelScope)

    val posts = combine(raw, context, visibility, repository.posts) { data, current, options, _ ->
        data.map { post -> current?.session?.let { repository.current(it, post) } ?: post }
            .filter { post -> current?.favorites == true && post.hasConfirmedFavorite() || options.deniers(post, current?.rules.orEmpty()).isEmpty() }
    }.cachedIn(viewModelScope)
    val visibleLoaded = combine(loaded, context, visibility, repository.posts) { posts, current, options, _ ->
        posts.map { current?.session?.let { session -> repository.current(session, it) } ?: it }
            .filter { current?.favorites == true && it.hasConfirmedFavorite() || options.deniers(it, current?.rules.orEmpty()).isEmpty() }
    }.stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())
    fun toggleSelection(id: Long) { savedState["selection"] = if (id in selection.value) selection.value - id else selection.value + id }
    fun clearSelection() { savedState["selection"] = emptyList<Long>() }
    fun toggleSelectAll() { savedState["selection"] = toggleAvailableSelection(visibleLoaded.value.map { it.id }, selection.value).toList() }
    fun enqueueSelection(download: Boolean) {
        val session = sessions.session.value ?: return
        val snapshot = visibleLoaded.value.filter { it.id in selection.value }
        tasks.submit(session.identity, snapshot, if (download) cc.neonteam.e1547.feature.tasks.TaskAction.DOWNLOAD else null)
        clearSelection()
    }
    val hiddenPosts = combine(loaded, context, visibility, repository.posts) { posts, current, options, _ ->
        val deniers = posts.map { post -> current?.session?.let { repository.current(it, post) } ?: post }
            .filterNot { current?.favorites == true && it.hasConfirmedFavorite() }
            .map { options.deniers(it, current?.rules.orEmpty()) }.filter { it.isNotEmpty() }
        HiddenPosts(deniers.flatten().groupingBy { it }.eachCount(), deniers.size)
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), HiddenPosts())

    init {
        viewModelScope.launch {
            combine(visibleLoaded, catalogLoad) { posts, load -> posts to load }.collect { (posts, load) ->
                if (!load.loading) savedState["selection"] = selection.value.filter { selected -> posts.any { it.id == selected } }
            }
        }
        viewModelScope.launch {
            combine(loaded, context, visibility, catalogLoad, repository.posts) { posts, current, options, load, _ ->
                repository.updateCatalog(sourceId, current?.session, current?.query,
                    posts.map { post -> current?.session?.let { repository.current(it, post) } ?: post }
                        .filter { current?.favorites == true && it.hasConfirmedFavorite() || options.deniers(it, current?.rules.orEmpty()).isEmpty() }, load)
            }.collect()
        }
    }
    override fun onCleared() { repository.release(sourceId) }

    fun initialize(mode: String, query: String = "") {
        if (savedState.get<Boolean>("initialized") == true) return
        savedState["initialized"] = true
        savedState["mode"] = mode
        savedState["query"] = when { mode == "hot" && query.isEmpty() -> "order:rank"; mode == "pool" -> "pool:$query"; else -> query }
        if (mode == "pool") AppLog.record(DiagnosticLevel.DEBUG, "pools", "reader.initialized", mapOf(
            "layout" to JsonPrimitive(poolLayout.value.name), "newest" to JsonPrimitive(SearchExpression.parse(this.query.value)["order"] == "new")))
    }
    fun layout(value: PostLayout) {
        AppLog.record(DiagnosticLevel.DEBUG, "posts", "layout.changed", mapOf("poolLocal" to JsonPrimitive(mode.value == "pool"), "layout" to JsonPrimitive(value.name)))
        if (mode.value == "pool") savedState["poolLayout"] = value
        else viewModelScope.launch { globals.postLayout(value) }
    }
    fun tileSize(value: Int) { viewModelScope.launch { globals.tileSize(value) } }
    fun showPostInfo(value: Boolean) { viewModelScope.launch { globals.showPostInfo(value) } }
    fun mode(value: String) { savedState["mode"] = value }
    fun search(value: String) {
        if (mode.value == "home") sessions.session.value?.let { session ->
            viewModelScope.launch { identities.homeTags(session.identity.id, value) }
        } else savedState["query"] = value
        mutableSuggestions.value = emptyList()
    }
    fun setFiltering(enabled: Boolean) { mutableVisibility.update { it.copy(enabled = enabled) } }
    fun allowRule(rule: String, allow: Boolean = true) {
        mutableVisibility.update { it.copy(allowedRules = if (allow) it.allowedRules + rule else it.allowedRules - rule) }
    }
    fun resetExceptions() { mutableVisibility.update { it.copy(allowedRules = emptySet(), allowedPosts = emptySet()) } }
    fun allowPost(id: Long) { mutableVisibility.update { it.copy(allowedPosts = it.allowedPosts + id) } }
    fun autocomplete(text: String, cursor: Int) {
        suggestionJob?.cancel()
        val token = SearchCompletion.token(text, cursor)
        if (token.text.isBlank()) { mutableSuggestions.value = emptyList(); return }
        val session = sessions.session.value ?: return
        suggestionJob = viewModelScope.launch {
            delay(250)
            try {
                val suggestions = MetatagSuggestions.suggest(token.prefix + token.text, tags = { session.client.awaitAutocomplete(it).tags },
                    pools = { session.client.awaitPools(1, mapOf("search[name_matches]" to it, "search[order]" to "post_count"), Metatags.SUGGESTION_LIMIT).pools },
                    users = { name -> session.client.awaitUsers(1, mapOf("search[name_matches]" to "$name*", "search[order]" to "post_upload_count"), Metatags.SUGGESTION_LIMIT).users.map { it.name } })
                if (sessions.isCurrent(session)) mutableSuggestions.value = suggestions
            } catch (error: Exception) { if (error is CancellationException) throw error; mutableSuggestions.value = emptyList() }
        }
    }
    /** A pulled refresh: its first page is compared with the one shown now. */
    fun refreshRequested() {
        refreshNoteJob?.cancel()
        mutableRefreshNote.value = null
        pendingRefresh = PendingRefresh(sourceGeneration.get(), context.value?.query, firstPage)
    }
    private fun firstPageSettled(query: String, generation: Int, failed: Boolean) {
        val pending = pendingRefresh ?: return
        if (generation <= pending.generation || pending.query != query || context.value?.query != query) return
        pendingRefresh = null
        val note = RefreshNote.after(pending.before, firstPage, failed)
        AppLog.record(DiagnosticLevel.DEBUG, "posts", "refresh.settled", mapOf("failed" to JsonPrimitive(failed),
            "before" to JsonPrimitive(pending.before?.size), "after" to JsonPrimitive(firstPage?.size), "note" to JsonPrimitive(note?.name)))
        if (note == null) return
        mutableRefreshNote.value = note
        refreshNoteJob = viewModelScope.launch { delay(RefreshNote.VISIBLE_MILLIS); mutableRefreshNote.value = null }
    }
    fun openPost(id: Long) {
        val current = context.value ?: return
        val options = visibility.value
        val visible = loaded.value.map { repository.current(current.session, it) }
            .filter { current.favorites && it.hasConfirmedFavorite() || options.deniers(it, current.rules).isEmpty() }
        val changeQuery: ((String) -> Unit)? = if (mode.value != "pool" && current.timeline == null) { value ->
            if (sessions.isCurrent(current.session) && context.value?.query == current.query) search(value)
        } else null
        repository.openViewer(sourceId, current.session, current.query, visible, id, catalogLoad.value, onChangeQuery = changeQuery) {
            if (catalogLoad.value.error != null) pager?.retry() else pager?.append()
        }
    }
}

private class PendingRefresh(val generation: Int, val query: String?, val before: List<Long>?)
