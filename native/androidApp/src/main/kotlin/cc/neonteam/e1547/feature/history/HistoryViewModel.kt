package cc.neonteam.e1547.feature.history

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.paging.PagingData
import androidx.paging.cachedIn
import cc.neonteam.e1547.core.identity.IdentityRepository
import cc.neonteam.e1547.core.storage.HistoryDescription
import cc.neonteam.e1547.core.storage.HistorySummary
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*

@OptIn(ExperimentalCoroutinesApi::class)
@HiltViewModel
class HistoryViewModel @Inject constructor(private val repository: HistoryRepository, private val identities: IdentityRepository, val sessions: cc.neonteam.e1547.core.api.ApiSessionProvider) : ViewModel() {
    private val identity = MutableStateFlow("")
    private val filter = MutableStateFlow(HistoryFilter())
    val rows = combine(identity, filter) { id, query -> id to query }.flatMapLatest { (id, query) ->
        if (id.isEmpty()) flowOf(PagingData.empty<HistorySummary>()) else repository.pages(id, query)
    }.cachedIn(viewModelScope)
    val preferences = identity.flatMapLatest { if (it.isEmpty()) flowOf(null) else identities.preferences(it) }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    private val mutableError = MutableStateFlow(false)
    val error = mutableError.asStateFlow()
    private var descriptionJob: Job? = null
    private val mutableDescription = MutableStateFlow<HistoryDescriptionState?>(null)
    val description = mutableDescription.asStateFlow()
    fun initialize(id: String) { if (identity.value != id) dismissDescription(); identity.value = id }
    fun filter(value: HistoryFilter) { filter.value = value }
    fun showDescription(row: Long) {
        dismissDescription()
        val owner = identity.value
        mutableDescription.value = HistoryDescriptionState(row, loading = true)
        descriptionJob = viewModelScope.launch {
            try {
                val value = repository.description(owner, row)
                ensureActive()
                if (owner == identity.value) mutableDescription.value = HistoryDescriptionState(row, entry = value)
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                if (owner == identity.value) mutableDescription.value = HistoryDescriptionState(row, failed = true)
            }
        }
    }
    fun dismissDescription() { descriptionJob?.cancel(); descriptionJob = null; mutableDescription.value = null }
    fun delete(ids: List<Long>) { val owner = identity.value; if (mutableDescription.value?.id?.let(ids::contains) == true) dismissDescription(); operate { repository.delete(owner, ids) } }
    fun clear() { val owner = identity.value; dismissDescription(); operate { repository.clear(owner) } }
    fun settings(write: Boolean, trim: Boolean) { val owner = identity.value; operate { identities.historySettings(owner, write, trim) } }
    private fun operate(block: suspend () -> Unit) { viewModelScope.launch {
        mutableError.value = false
        try { block() } catch (error: Exception) { if (error is CancellationException) throw error; mutableError.value = true }
    } }
}

data class HistoryDescriptionState(val id: Long, val loading: Boolean = false, val entry: HistoryDescription? = null, val failed: Boolean = false)
