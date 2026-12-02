package cc.neonteam.e1547.feature.posts

import cc.neonteam.e1547.feature.history.HistoryRepository
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import cc.neonteam.e1547.AppError
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.identity.IdentityRepository
import cc.neonteam.e1547.core.logs.AppLog
import cc.neonteam.e1547.core.logs.DiagnosticLevel
import cc.neonteam.e1547.core.storage.GlobalPreferences
import cc.neonteam.e1547.core.storage.GlobalSettings
import cc.neonteam.e1547.toAppError
import cc.neonteam.e1547.feature.blacklist.BlacklistMatcher
import dagger.hilt.android.lifecycle.HiltViewModel
import cc.neonteam.e1547.feature.follows.FollowRepository
import cc.neonteam.e1547.core.storage.SavedExpressionRecord
import e1547.api.ApiPost
import e1547.api.ApiPostSummary
import javax.inject.Inject
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonPrimitive

data class PostDetailState(val selectedId: Long = 0, val posts: List<ApiPost> = emptyList(), val loading: Boolean = false,
    val error: AppError? = null, val allowedPosts: Set<Long> = emptySet(), val gallery: CatalogLoad? = null, val closed: Boolean = false,
    val originatingQuery: String? = null)

sealed interface RecommendationState {
    data object Loading : RecommendationState
    data object Failed : RecommendationState
    data class Loaded(val posts: List<ApiPostSummary>) : RecommendationState
}

@OptIn(ExperimentalCoroutinesApi::class)
@HiltViewModel
class PostDetailViewModel @Inject constructor(
    val sessions: ApiSessionProvider,
    private val identities: IdentityRepository,
    private val repository: PostsRepository,
    val mutations: PostMutations,
    private val globals: GlobalPreferences,
    private val savedState: SavedStateHandle,
    private val history: HistoryRepository,
    private val tasks: cc.neonteam.e1547.feature.tasks.TaskRepository,
    private val shares: cc.neonteam.e1547.core.files.FileShareService,
    followRepository: FollowRepository,
) : ViewModel() {
    private var shareJob: Job? = null
    val sharing = MutableStateFlow(false)
    val sharedFile = MutableStateFlow<Pair<android.net.Uri, String>?>(null)
    val shareError = MutableStateFlow<cc.neonteam.e1547.feature.tasks.TaskError?>(null)
    fun consumeShare() { sharedFile.value = null }
    fun share(post: ApiPost) {
        val session = sessions.session.value ?: return
        if (sharing.value) return
        sharing.value = true; shareError.value = null
        shareJob = viewModelScope.launch {
            try { val uri = shares.prepare(post, session); if (sessions.isCurrent(session)) sharedFile.value = uri to post.fileExtension }
            catch (error: Exception) { if (error is kotlinx.coroutines.CancellationException) throw error; shareError.value = (error as? cc.neonteam.e1547.feature.tasks.TaskException)?.reason ?: cc.neonteam.e1547.feature.tasks.TaskError.NETWORK }
            finally { sharing.value = false }
        }
    }
    private val mutable = MutableStateFlow(PostDetailState(selectedId = savedState["post_id"] ?: 0L))
    val state = mutable.asStateFlow()
    val settings = globals.settings.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), GlobalSettings())
    val rules = sessions.session.flatMapLatest { session ->
        if (session == null) flowOf<List<String>?>(null) else identities.preferences(session.identity.id).map { it?.blacklist?.lines() }
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    val follows = sessions.session.flatMapLatest { session ->
        if (session == null) flowOf(emptyList()) else followRepository.observe(session.identity.id)
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList<SavedExpressionRecord>())
    private val mutableRecommendations = MutableStateFlow<Map<Long, RecommendationState>>(emptyMap())
    val recommendations = mutableRecommendations.asStateFlow()
    private var loadJob: Job? = null
    /** A gallery this detail loads itself (children, recommendations) instead of claiming a grid's catalog. */
    private var galleryQuery: String? = null
    private var galleryPage = 1
    private var galleryJob: Job? = null
    private var initialized = false
    private var identityKey: String? = null
    private var boundViewer: ViewerContext? = null
    private var contentGeneration: Long? = null
    init {
        viewModelScope.launch {
            sessions.session.collect { session ->
                shareJob?.cancel(); sharedFile.value = null; shareError.value = null
                loadJob?.cancel()
                mutableRecommendations.value = emptyMap()
                val key = session?.let { "${it.identity.id}:${it.identity.host}:${it.identity.username}:${it.identity.revision}:${it.generation}" }
                if (session != null && initialized) {
                    if (identityKey != key) { contentGeneration = null; mutable.update { it.copy(posts = emptyList(), allowedPosts = emptySet()) } }
                    if (galleryQuery != null) loadGallery(reset = true) else load(it = mutable.value.selectedId)
                }
                identityKey = key
            }
        }
        viewModelScope.launch {
            combine(repository.viewer, sessions.session) { catalog, session -> catalog to session }.collect { (catalog, session) ->
                val source = boundViewer ?: return@collect
                if (catalog?.sourceId != source.sourceId || catalog.query != source.query || !source.matches(session) || !catalog.matches(session)) {
                    contentGeneration = null
                    log("admission.rejected")
                    mutable.update { it.copy(closed = true, originatingQuery = null, allowedPosts = emptySet()) }
                } else {
                    contentGeneration = catalog.generation
                    log("admission.updated", count = catalog.posts.size)
                    mutable.update { state -> state.copy(posts = catalog.posts, gallery = catalog.load,
                        originatingQuery = catalog.query.takeIf { catalog.canEditQuery },
                        closed = !catalog.load.loading && catalog.load.error == null && catalog.posts.none { it.id == state.selectedId }) }
                }
            }
        }
        viewModelScope.launch {
            repository.posts.collect {
                val session = sessions.session.value ?: return@collect
                mutable.update { state -> state.copy(posts = state.posts.map { repository.current(session, it) }) }
            }
        }
    }
    fun download(post: ApiPost) { sessions.session.value?.let { tasks.submit(it.identity, listOf(post), cc.neonteam.e1547.feature.tasks.TaskAction.DOWNLOAD) } }
    fun initialize(id: Long, gallery: String? = null) {
        if (initialized) return
        initialized = true
        val selected = mutable.value.selectedId.takeIf { it > 0 } ?: id
        if (gallery != null) {
            galleryQuery = gallery
            savedState["post_id"] = selected
            mutable.value = PostDetailState(selected)
            loadGallery(reset = true)
            return
        }
        val session = sessions.session.value
        val context = repository.claimViewer(session, selected, savedState["gallery_source"])
        boundViewer = context
        contentGeneration = context?.generation
        log("admission.bound", count = context?.posts?.size ?: 0)
        savedState["gallery_source"] = context?.sourceId
        savedState["gallery_query"] = context?.query
        mutable.value = PostDetailState(selected, context?.posts.orEmpty(), gallery = context?.load,
            originatingQuery = context?.query?.takeIf { context.canEditQuery })
        savedState["post_id"] = selected
        load(selected)
    }
    fun select(id: Long) {
        if (mutable.value.selectedId == id) return
        savedState["post_id"] = id
        mutable.update { it.copy(selectedId = id, error = null) }
        load(id)
    }
    fun retry() { load(mutable.value.selectedId) }
    fun changeQuery(query: String) { boundViewer?.let { repository.changeViewerQuery(it, sessions.session.value, query) } }
    fun extend() { if (galleryQuery != null) loadGallery(reset = false) else repository.requestNext() }
    fun loadRecommendations(id: Long) {
        val session = sessions.session.value ?: return
        if (id in mutableRecommendations.value) return
        mutableRecommendations.update { it + (id to RecommendationState.Loading) }
        viewModelScope.launch {
            val response = session.client.awaitArtistRecommendations(id)
            if (!sessions.isCurrent(session)) return@launch
            mutableRecommendations.update { it + (id to if (response.error != null) RecommendationState.Failed else RecommendationState.Loaded(response.posts)) }
        }
    }
    fun allow(id: Long) {
        if (mutable.value.closed || contentGeneration != sessions.session.value?.generation) { log("admission.rejected", postId = id); return }
        log("admission.allowed", postId = id)
        mutable.update { it.copy(allowedPosts = it.allowedPosts + id) }
    }
    fun canDisplay(post: ApiPost, rules: List<String>?): Boolean {
        val session = sessions.session.value ?: return false
        if (mutable.value.closed || contentGeneration != session.generation) return false
        val admitted = currentCatalog(session)?.posts?.any { it.id == post.id } == true
        return admitted || post.hasConfirmedFavorite() || post.id in mutable.value.allowedPosts ||
            rules?.let { !BlacklistMatcher.denies(post.blacklistProjection(), it) } == true
    }
    fun recordVisit(session: NativeSession, post: ApiPost): Boolean {
        val state = mutable.value
        if (!sessions.isCurrent(session) || contentGeneration != session.generation || state.closed || state.selectedId != post.id ||
            state.posts.none { it.id == post.id } || boundViewer != null && currentCatalog(session)?.posts?.any { it.id == post.id } != true) {
            log("visit.rejected", postId = post.id)
            return false
        }
        log("visit.requested", postId = post.id)
        history.post(session.identity, post)
        return true
    }
    private fun currentCatalog(session: NativeSession): ViewerContext? {
        val source = boundViewer?.takeIf { it.matches(session) } ?: return null
        return repository.viewer.value?.takeIf { it.matches(session) && it.sourceId == source.sourceId && it.query == source.query }
    }
    private fun log(event: String, postId: Long? = null, count: Int? = null) {
        AppLog.record(DiagnosticLevel.DEBUG, "PostDetail", event, mapOf("post" to JsonPrimitive(postId),
            "count" to JsonPrimitive(count), "generation" to JsonPrimitive(contentGeneration)))
    }
    fun position(id: Long): Long = savedState.get<HashMap<String, Long>>("positions")?.get(id.toString()) ?: 0L
    fun savePosition(id: Long, value: Long) {
        val positions = savedState.get<HashMap<String, Long>>("positions")?.toMutableMap() ?: mutableMapOf()
        positions[id.toString()] = value
        savedState["positions"] = HashMap(positions)
    }
    fun mute(value: Boolean) { viewModelScope.launch { globals.muted(value) } }
    private fun loadGallery(reset: Boolean) {
        val query = galleryQuery ?: return
        val session = sessions.session.value ?: return
        if (reset) { galleryJob?.cancel(); galleryPage = 1 } else if (galleryJob?.isActive == true || mutable.value.gallery?.exhausted == true) return
        val page = galleryPage
        mutable.update { state -> state.copy(loading = state.posts.isEmpty(), gallery = CatalogLoad(loading = true)) }
        galleryJob = viewModelScope.launch {
            val version = repository.requestVersion(session)
            val response = session.client.awaitPosts(page, RelatedGallery.PAGE_LIMIT, mapOf("tags" to query))
            if (!sessions.isCurrent(session)) return@launch
            response.error?.let { error -> mutable.update { it.copy(loading = false, gallery = CatalogLoad(error = error)) }; return@launch }
            repository.acceptRemote(session, response.posts, version)
            contentGeneration = session.generation
            val rules = identities.preferences(session.identity.id).first()?.blacklist?.lines().orEmpty()
            val parent = SearchExpression.parse(query)["parent"]?.toLongOrNull()
            val more = RelatedGallery.hasNext(query, response.rawCount, parent?.let { repository.posts.value[it]?.children?.size } ?: 0)
            galleryPage = page + 1
            val incoming = RelatedGallery.arrange(query, response.posts).map { repository.current(session, it) }
            val state = mutable.value
            val shown = RelatedGallery.visible(incoming, state.selectedId, rules)
            log("gallery.loaded", postId = state.selectedId, count = shown.size)
            // Like the reference, a post its own gallery does not contain still opens on its own.
            if (page == 1 && shown.none { it.id == state.selectedId }) {
                mutable.value = state.copy(posts = emptyList(), gallery = CatalogLoad(exhausted = true))
                load(state.selectedId)
                return@launch
            }
            mutable.value = state.copy(posts = if (page == 1) shown else (state.posts + shown).distinctBy { it.id }, loading = false,
                gallery = CatalogLoad(exhausted = !more))
        }
    }
    private fun load(it: Long) {
        if (it <= 0) return
        val session = sessions.session.value ?: return
        loadJob?.cancel()
        mutable.update { state -> state.copy(loading = true, error = null) }
        loadJob = viewModelScope.launch {
            val version = repository.requestVersion(session)
            val response = session.client.awaitPost(it)
            if (!sessions.isCurrent(session) || mutable.value.selectedId != it) return@launch
            response.post?.let { post -> contentGeneration = session.generation; repository.acceptRemote(session, listOf(post), version) }
            mutable.update { state ->
                val post = response.post?.let { repository.current(session, it) }
                val posts = if (post == null) state.posts else if (state.posts.any { item -> item.id == post.id }) state.posts.map { item -> if (item.id == post.id) post else item } else state.posts + post
                state.copy(posts = posts, loading = false, error = response.error?.toAppError())
            }
        }
    }
}
