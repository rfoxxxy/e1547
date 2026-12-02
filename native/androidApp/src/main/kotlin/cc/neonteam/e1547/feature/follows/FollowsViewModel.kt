package cc.neonteam.e1547.feature.follows

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import cc.neonteam.e1547.AppError
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.identity.IdentityRepository
import cc.neonteam.e1547.core.storage.*
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*

@OptIn(ExperimentalCoroutinesApi::class)
@HiltViewModel
class FollowsViewModel @Inject constructor(val sessions: ApiSessionProvider, private val repository: FollowRepository,
    val sync: FollowSync, private val globals: GlobalPreferences, identities: IdentityRepository) : ViewModel() {
    private val identity = MutableStateFlow("")
    private val mutableLoaded = MutableStateFlow(false)
    val loaded = mutableLoaded.asStateFlow()
    val rows = identity.flatMapLatest { if (it.isEmpty()) flowOf(emptyList()) else repository.observe(it).onEach { mutableLoaded.value = true } }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())
    val preferences = identity.flatMapLatest { if (it.isEmpty()) flowOf(null) else identities.preferences(it) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    val settings = globals.settings.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), GlobalSettings())
    private val mutableError = MutableStateFlow<AppError?>(null)
    val error = mutableError.asStateFlow()
    private val mutableSaving = MutableStateFlow(false)
    val saving = mutableSaving.asStateFlow()
    fun initialize(id: String) { identity.value = id; sync.start(id) }
    fun refresh(force: Boolean = true) { sync.start(identity.value, force) }
    fun cancel() { sync.cancel(identity.value) }
    fun unseen(value: Boolean) { viewModelScope.launch { globals.unseenOnly(value) } }
    fun remove(row: SavedExpressionRecord) = edit { repository.dao.removeTracked(row.identityId, row.expression) }
    fun read(row: SavedExpressionRecord) = edit { repository.read(row.identityId, row.expression) }
    fun readAll() = edit { repository.dao.all(identity.value).forEach { repository.read(it.identityId, it.expression) } }
    fun readSelected(ids: Set<Long>, done: () -> Unit) {
        val owner = identity.value
        edit { ids.forEach { repository.dao.findId(owner, it)?.let { row -> repository.read(owner, row.expression) } }; done() }
    }
    fun removeSelected(ids: Set<Long>, done: () -> Unit) {
        val owner = identity.value
        edit { ids.forEach { repository.dao.findId(owner, it)?.let { row -> repository.dao.removeTracked(owner, row.expression) } }; done() }
    }
    fun changeTypes(ids: Set<Long>, type: SavedExpressionType, done: () -> Unit) {
        val owner = identity.value
        edit { repository.dao.changeTypes(owner, ids, type); done(); sync.start(owner) }
    }
    fun saveLists(lists: Map<SavedExpressionType, List<String>>, done: () -> Unit) = edit {
        repository.dao.editLists(identity.value, lists); done(); sync.start(identity.value)
    }
    fun save(row: SavedExpressionRecord?, expression: String, title: String?, type: SavedExpressionType, done: () -> Unit) = edit {
        repository.dao.edit(identity.value, row?.id, expression.trim(), title?.trim()?.ifBlank { null }, type)
        done(); sync.start(identity.value)
    }
    private fun edit(block: suspend () -> Unit) {
        if (mutableSaving.value) return
        viewModelScope.launch {
            mutableSaving.value = true; mutableError.value = null
            try { block() } catch (error: Exception) { if (error is CancellationException) throw error; mutableError.value = AppError.STORAGE }
            finally { mutableSaving.value = false }
        }
    }
}
