package cc.neonteam.e1547.feature.pools

import cc.neonteam.e1547.feature.history.HistoryRepository
import android.net.Uri
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import cc.neonteam.e1547.AppError
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.toAppError
import cc.neonteam.e1547.core.identity.IdentityRepository
import cc.neonteam.e1547.core.logs.AppLog
import cc.neonteam.e1547.core.logs.DiagnosticLevel
import cc.neonteam.e1547.core.storage.GlobalPreferences
import cc.neonteam.e1547.core.storage.GlobalSettings
import dagger.hilt.android.lifecycle.HiltViewModel
import e1547.api.ApiPool
import e1547.api.ApiPost
import javax.inject.Inject
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive

@Serializable
data class PoolReaderLocation(val id: Long, val newest: Boolean = false) {
    val initialQuery: String get() = "$id" + if (newest) " order:new" else ""
    companion object {
        fun fromArgument(value: String?): PoolReaderLocation? = value?.toLongOrNull()?.let { PoolReaderLocation(it) }
            ?: runCatching { Json.decodeFromString<PoolReaderLocation>(value.orEmpty()) }.getOrNull()
    }
}

data class PoolsState(val items: List<ApiPool> = emptyList(), val pool: ApiPool? = null, val loading: Boolean = false,
    val error: AppError? = null, val end: Boolean = false, val page: Int = 0, val covers: Map<Long, ApiPost> = emptyMap())
@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
@HiltViewModel
class PoolsViewModel @Inject constructor(val sessions: ApiSessionProvider, private val savedState: SavedStateHandle, identities: IdentityRepository,
    private val history: HistoryRepository, globals: GlobalPreferences) : ViewModel() {
    private val mutable = MutableStateFlow(PoolsState())
    val state = mutable.asStateFlow()
    val settings = globals.settings.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), GlobalSettings())
    val rules = sessions.session.flatMapLatest { session ->
        if (session == null) flowOf<List<String>?>(null) else identities.preferences(session.identity.id).map { it?.blacklist?.lines() }
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    private val hasRestoredFilters = savedState.contains("filters")
    val query = savedState.getStateFlow("filters", hashMapOf<String, String>())
    private var id: Long? = null
    private var initialized = false
    private var page = 0
    private var job: Job? = null
    private val coverJobs = mutableListOf<Job>()
    private val requestedCovers = mutableSetOf<Long>()
    init { viewModelScope.launch { sessions.session.collect { if (initialized) refresh() } } }
    fun initialize(id: Long?, initialQuery: Map<String, String> = emptyMap()) {
        if (initialized) return
        this.id = id
        if (!hasRestoredFilters) savedState["filters"] = HashMap(initialQuery.filterValues(String::isNotBlank))
        initialized = true
        AppLog.record(DiagnosticLevel.DEBUG, "pools", "route.initialized", mapOf("poolId" to JsonPrimitive(id),
            "restoredFilters" to JsonPrimitive(hasRestoredFilters), "filterCount" to JsonPrimitive(query.value.size)))
        refresh()
    }
    fun search(value: Map<String, String>) {
        savedState["filters"] = HashMap(value.filterValues(String::isNotBlank))
        AppLog.record(DiagnosticLevel.DEBUG, "pools", "search.submitted", mapOf("filterCount" to JsonPrimitive(query.value.size)))
        refresh()
    }
    fun refresh() {
        job?.cancel(); coverJobs.forEach(Job::cancel); coverJobs.clear(); requestedCovers.clear()
        page = 0; mutable.value = PoolsState(); load()
    }
    fun load() {
        val session = sessions.session.value ?: return
        if (mutable.value.loading || mutable.value.end) return
        mutable.update { it.copy(loading = true, error = null) }
        job = viewModelScope.launch {
            val selected = id
            if (selected != null) {
                val response = session.client.awaitPool(selected)
                if (sessions.isCurrent(session) && response.error == null) response.pool?.let {
                    history.record(session.identity, "/pools/${it.id}", "ITEMS", "POOLS", it.name, it.description.ifBlank { null })
                }
                if (sessions.isCurrent(session)) mutable.update { it.copy(pool = response.pool, loading = false, error = response.error?.toAppError()) }
            } else {
                val next = page + 1
                val response = session.client.awaitPools(next, query.value)
                if (!sessions.isCurrent(session)) return@launch
                mutable.update { it.copy(items = if (response.error == null) (it.items + response.pools).distinctBy(ApiPool::id) else it.items,
                    loading = false, error = response.error?.toAppError(), end = response.error == null && response.pools.isEmpty(), page = if (response.error == null) next else it.page) }
                if (response.error == null) {
                    page = next
                    // Every loaded pool, so an earlier page's failed cover is retried with this one.
                    loadCovers(session, mutable.value.items)
                    if (next == 1) history.record(session.identity, "/pools?" + query.value.entries.joinToString("&") { "${Uri.encode(it.key)}=${Uri.encode(it.value)}" }, "SEARCHES", "POOLS",
                        subtitle = response.pools.take(5).joinToString("\n") { "* \"${it.name.replace('_', ' ').replace('\"', '\'')}\":/pools/${it.id}" }.ifBlank { null })
                }
            }
        }
    }
    /** Each page's new covers arrive in one id lookup that includes hidden posts, as the reference's does. */
    private fun loadCovers(session: NativeSession, pools: List<ApiPool>) {
        val ids = PoolCovers.coverIds(pools, requestedCovers)
        if (ids.isEmpty()) return
        requestedCovers += ids
        coverJobs += viewModelScope.launch {
            // e621's documented page maximum, as in the pool reader's id lookup.
            for (chunk in ids.chunked(320)) {
                val response = session.client.awaitPosts(1, chunk.size, mapOf("tags" to PoolCovers.query(chunk)))
                if (!sessions.isCurrent(session)) return@launch
                // A failed batch stays empty until the next page or refresh asks again.
                if (response.error != null) { requestedCovers -= chunk.toSet(); continue }
                mutable.update { it.copy(covers = it.covers + response.posts.associateBy(ApiPost::id)) }
            }
        }
    }
}
