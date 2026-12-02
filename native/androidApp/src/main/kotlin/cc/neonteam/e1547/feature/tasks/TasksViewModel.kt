package cc.neonteam.e1547.feature.tasks

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import cc.neonteam.e1547.core.storage.GlobalPreferences
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*

@OptIn(ExperimentalCoroutinesApi::class)
@HiltViewModel
class TasksViewModel @Inject constructor(val repository: TaskRepository, private val globals: GlobalPreferences,
    sessions: cc.neonteam.e1547.core.api.ApiSessionProvider, identities: cc.neonteam.e1547.core.identity.IdentityRepository) : ViewModel() {
    val session = sessions.session
    val rules = sessions.session.flatMapLatest { current -> if (current == null) flowOf<List<String>?>(null) else identities.preferences(current.identity.id).map { it?.blacklist?.lines() } }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    fun bulk(owner: String, snapshot: List<TaskRecord>, operation: String) {
        viewModelScope.launch {
            snapshot.forEach { task ->
                try {
                    when (operation) {
                        "cancel" -> if (task.active && task.status != TaskStatus.PUBLISHING) repository.cancel(owner, task.id)
                        "retry" -> if (!task.needsReconciliation && task.status in setOf(TaskStatus.FAILED, TaskStatus.CANCELED, TaskStatus.PAUSED)) repository.retry(owner, task.id)
                        "check" -> if (task.needsReconciliation) repository.reconcile(owner, task.id)
                        "dismiss" -> if (!task.active) repository.dismiss(owner, task.id)
                    }
                } catch (failure: Exception) { if (failure is CancellationException) throw failure; error.value = (failure as? TaskException)?.reason ?: TaskError.STORAGE }
            }
        }
    }
    val identity = globals.settings.map { it.activeIdentity }.distinctUntilChanged().stateIn(viewModelScope, SharingStarted.Eagerly, null)
    val records = identity.flatMapLatest { id -> if (id == null) flowOf(emptyList()) else repository.observe(id) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())
    val directory = globals.settings.map { it.downloadDirectory }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    val directoryName = directory.mapLatest { it?.let { uri -> repository.directoryName(uri) } }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    val busy = MutableStateFlow<Set<Long>>(emptySet())
    val error = MutableStateFlow<TaskError?>(null)
    init {
        viewModelScope.launch { repository.error.filterNotNull().collect { error.value = it } }
        viewModelScope.launch { identity.collect { error.value = null } }
    }
    fun clearError() { error.value = null }
    fun cancel(id: Long) = action(id) { owner -> repository.cancel(owner, id) }
    fun retry(id: Long) = action(id) { owner -> repository.retry(owner, id) }
    fun reconcile(id: Long) = action(id) { owner -> repository.reconcile(owner, id) }
    fun dismiss(id: Long) = action(id) { owner -> repository.dismiss(owner, id) }
    fun cancelAll() = action { repository.cancelAll(it) }
    fun clearDone() = action { repository.clearDone(it) }
    fun chooseDirectory() = action { repository.requestFolder(it) }
    fun forgetDirectory() = action { repository.forgetDirectory() }
    private fun action(id: Long = -1, block: suspend (String) -> Unit) {
        val owner = identity.value ?: return
        if (id in busy.value) return
        error.value = null
        repository.error.value = null
        busy.update { it + id }
        viewModelScope.launch {
            try { block(owner) }
            catch (failure: Exception) {
                if (failure is CancellationException) throw failure
                error.value = when (failure) { is TaskException -> failure.reason; is cc.neonteam.e1547.feature.posts.ApiRequestException -> failure.failure.taskError(); else -> TaskError.STORAGE }
            } finally { busy.update { it - id } }
        }
    }
}
