package cc.neonteam.e1547.feature.community

import cc.neonteam.e1547.feature.history.HistoryRepository
import android.net.Uri
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import cc.neonteam.e1547.AppError
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.identity.IdentityRepository
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.toAppError
import dagger.hilt.android.lifecycle.HiltViewModel
import e1547.api.*
import javax.inject.Inject
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*

enum class DiscoveryKind { USER, WIKI, WIKIS, TAG }
data class DiscoveryState(val user: ApiUser? = null, val wiki: ApiWiki? = null, val pages: List<ApiWiki> = emptyList(),
    val avatar: ApiPost? = null, val loading: Boolean = false, val refreshing: Boolean = false, val end: Boolean = false, val missingWiki: Boolean = false,
    val error: AppError? = null)

@OptIn(ExperimentalCoroutinesApi::class)
@HiltViewModel
class DiscoveryViewModel @Inject constructor(val sessions: ApiSessionProvider, private val identities: IdentityRepository,
    private val expressions: SavedExpressionDao, private val mutations: CommunityMutations, private val history: HistoryRepository, private val sync: cc.neonteam.e1547.feature.follows.FollowSync) : ViewModel() {
    private val mutable = MutableStateFlow(DiscoveryState())
    val state = mutable.asStateFlow()
    val preferences = sessions.session.flatMapLatest { it?.let { identities.preferences(it.identity.id) } ?: flowOf(null) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    val saved = sessions.session.flatMapLatest { it?.let { expressions.observe(it.identity.id) } ?: flowOf(emptyList()) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())
    private var kind: DiscoveryKind? = null
    private var lookup = ""
    private var page = 1
    private var job: Job? = null
    init { viewModelScope.launch { sessions.session.collect { job?.cancel(); if (it != null && kind != null) refresh() } } }
    fun initialize(kind: DiscoveryKind, lookup: String) { if (this.kind == null) { this.kind = kind; this.lookup = lookup; refresh() } }
    fun search(text: String) { lookup = text; refresh() }
    fun refresh() { page = 1; load(true) }
    fun more() { if (!mutable.value.loading && !mutable.value.end) load(false) }
    private fun load(reset: Boolean) {
        val session = sessions.session.value ?: return
        val kind = kind ?: return
        job?.cancel(); mutable.update { it.copy(loading = true, refreshing = reset, error = null) }
        val currentPage = page
        job = viewModelScope.launch {
            var next = if (reset) DiscoveryState(loading = true) else mutable.value
            when (kind) {
                DiscoveryKind.USER -> {
                    val response = session.client.awaitUser(lookup)
                    val avatarId = response.user?.avatarId
                    val avatar = if (avatarId != null) session.client.awaitPost(avatarId).post else null
                    next = next.copy(user = response.user, avatar = avatar, error = response.error?.toAppError(), end = true)
                }
                DiscoveryKind.WIKI, DiscoveryKind.TAG -> {
                    val response = session.client.awaitWiki(lookup)
                    next = next.copy(wiki = response.wiki, missingWiki = response.error?.kind == ApiErrorKind.NOT_FOUND,
                        error = response.error?.takeUnless { it.kind == ApiErrorKind.NOT_FOUND }?.toAppError(), end = true)
                }
                DiscoveryKind.WIKIS -> {
                    val response = session.client.awaitWikis(currentPage, if (lookup.isBlank()) emptyMap() else mapOf("search[title]" to lookup))
                    next = next.copy(pages = (next.pages + response.pages).distinctBy { it.id }, error = response.error?.toAppError(), end = response.pages.isEmpty())
                }
            }
            if (sessions.isCurrent(session) && next.error == null && reset) {
                when (kind) {
                    DiscoveryKind.USER -> next.user?.let { history.record(session.identity, "/users/${Uri.encode(it.name)}", "ITEMS", "USERS", thumbnails = listOfNotNull(next.avatar?.sampleUrl)) }
                    DiscoveryKind.WIKI, DiscoveryKind.TAG -> next.wiki?.let { history.record(session.identity, "/wiki_pages/${Uri.encode(it.title)}", "ITEMS", "WIKIS", subtitle = it.body.ifBlank { null }) }
                    DiscoveryKind.WIKIS -> history.record(session.identity, "/wiki_pages?search[title]=${Uri.encode(lookup)}", "SEARCHES", "WIKIS",
                        subtitle = next.pages.take(5).joinToString("\n") { "* \"${it.title.replace('\"', '\'')}\":/wiki_pages/${it.id}" }.ifBlank { null })
                }
            }
            if (sessions.isCurrent(session)) { mutable.value = next.copy(loading = false, refreshing = false); if (next.error == null) page = currentPage + 1 }
        }
    }
    fun save(expression: String, type: SavedExpressionType) {
        val session = sessions.session.value ?: return
        viewModelScope.launch {
            try { if (sessions.isCurrent(session)) { expressions.toggle(session.identity.id, expression.trim(), type); sync.start(session.identity.id) } }
            catch (error: Exception) { if (error is CancellationException) throw error; if (sessions.isCurrent(session)) mutable.update { it.copy(error = AppError.STORAGE) } }
        }
    }
    fun block(rule: String, sync: Boolean = false) {
        val session = sessions.session.value ?: return
        viewModelScope.launch {
            try {
                val current = identities.currentPreferences(session.identity.id) ?: return@launch
                if (!sessions.isCurrent(session)) return@launch
                val lines = current.blacklist.lines()
                val next = if (lines.any { it.trim() == rule }) lines.filterNot { it.trim() == rule }.joinToString("\n")
                    else (lines.filter(String::isNotBlank) + rule).joinToString("\n")
                if (!sync || session.identity.isGuest) identities.blacklist(session.identity.id, next, current.blacklist, expectedRevision = session.identity.revision)
                else {
                    val result = mutations.submit("blacklist:${session.identity.id}", session) {
                        if (!identities.blacklist(session.identity.id, next, current.blacklist, expectedRevision = session.identity.revision)) throw CancellationException()
                        try {
                            val response = session.client.awaitBlacklist(session.identity.username, next)
                            if (response.error != null) identities.blacklist(session.identity.id, current.blacklist, next, current.blacklistLocal, session.identity.revision)
                            else identities.blacklist(session.identity.id, next, next, local = false, expectedRevision = session.identity.revision)
                            response
                        } catch (error: CancellationException) {
                            withContext(NonCancellable) { identities.blacklist(session.identity.id, current.blacklist, next, current.blacklistLocal, session.identity.revision) }
                            throw error
                        }
                    }
                    if (sessions.isCurrent(session)) mutable.update { it.copy(error = result.error?.toAppError()) }
                }
            } catch (error: Exception) { if (error is CancellationException) throw error; if (sessions.isCurrent(session)) mutable.update { it.copy(error = AppError.STORAGE) } }
        }
    }
}
