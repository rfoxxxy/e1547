package cc.neonteam.e1547.feature.blacklist

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import cc.neonteam.e1547.AppError
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.identity.IdentityRepository
import cc.neonteam.e1547.toAppError
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*

data class BlacklistState(val text: String = "", val ready: Boolean = false, val busy: Boolean = false,
    val saved: Boolean = false, val error: AppError? = null)

@HiltViewModel
class BlacklistViewModel @Inject constructor(val sessions: ApiSessionProvider, private val identities: IdentityRepository,
    private val savedState: SavedStateHandle) : ViewModel() {
    private val mutable = MutableStateFlow(BlacklistState())
    val state = mutable.asStateFlow()
    private var job: Job? = null
    init { viewModelScope.launch { sessions.session.collect { session ->
        job?.cancel()
        if (session != null) {
            val preferences = identities.currentPreferences(session.identity.id)
            if (sessions.isCurrent(session)) mutable.update { it.copy(text = savedState["blacklist"] ?: preferences?.blacklist.orEmpty(), ready = preferences != null, busy = false) }
        }
    } } }
    fun text(value: String) { if (!mutable.value.busy) { savedState["blacklist"] = value; mutable.update { it.copy(text = value, error = null) } } }
    fun pull(onLoaded: (String) -> Unit = {}) {
        val session = sessions.session.value ?: return
        if (session.identity.isGuest || mutable.value.busy) return
        mutable.update { it.copy(busy = true, error = null) }
        job = viewModelScope.launch {
            try {
                val response = session.client.awaitAccount(session.identity.username)
                if (!sessions.isCurrent(session)) return@launch
                val next = response.account?.blacklistedTags
                if (next != null) { savedState["blacklist"] = next; mutable.update { it.copy(text = next) }; onLoaded(next) }
                mutable.update { it.copy(error = response.error?.toAppError()) }
            } finally { if (sessions.isCurrent(session)) mutable.update { it.copy(busy = false) } }
        }
    }
    fun save(push: Boolean) {
        val session = sessions.session.value ?: return
        val text = mutable.value.text
        if (mutable.value.busy || !mutable.value.ready || push && session.identity.isGuest) return
        mutable.update { it.copy(busy = true, error = null) }
        job = viewModelScope.launch {
            var previous: String? = null
            var previousLocal = false
            try {
                val before = identities.currentPreferences(session.identity.id) ?: return@launch
                previous = before.blacklist; previousLocal = before.blacklistLocal
                if (!sessions.isCurrent(session)) return@launch
                if (!identities.blacklist(session.identity.id, text, expectedRevision = session.identity.revision)) return@launch
                val error = if (push) session.client.awaitBlacklist(session.identity.username, text).error?.toAppError() else null
                if (error != null) identities.blacklist(session.identity.id, previous, text, previousLocal, session.identity.revision)
                else if (push) identities.blacklist(session.identity.id, text, text, local = false, expectedRevision = session.identity.revision)
                if (sessions.isCurrent(session)) mutable.update { it.copy(saved = error == null, error = error) }
            } catch (error: CancellationException) {
                if (push && previous != null) withContext(NonCancellable) { identities.blacklist(session.identity.id, previous, text, previousLocal, session.identity.revision) }
                throw error
            } catch (_: Exception) {
                if (previous != null) identities.blacklist(session.identity.id, previous, text, previousLocal, session.identity.revision)
                if (sessions.isCurrent(session)) mutable.update { it.copy(error = AppError.STORAGE) }
            } finally { if (sessions.isCurrent(session)) mutable.update { it.copy(busy = false) } }
        }
    }
}
