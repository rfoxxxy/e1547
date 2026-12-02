package cc.neonteam.e1547.feature.community

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import cc.neonteam.e1547.AppError
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.identity.IdentityRepository
import cc.neonteam.e1547.toAppError
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.*

data class MessageEditorState(val text: String = "", val ready: Boolean = false, val loading: Boolean = false,
    val saving: Boolean = false, val saved: Boolean = false, val locked: Boolean = false, val error: AppError? = null)

@HiltViewModel
class MessageEditorViewModel @Inject constructor(val sessions: ApiSessionProvider, private val mutations: CommunityMutations,
    private val savedState: SavedStateHandle, private val identities: IdentityRepository) : ViewModel() {
    private val mutable = MutableStateFlow(MessageEditorState(text = savedState["message"] ?: ""))
    val state = mutable.asStateFlow()
    private var target: MessageTarget? = null
    private var loadJob: Job? = null
    init { viewModelScope.launch { sessions.session.collect { loadJob?.cancel(); if (it != null && target != null) load() } } }
    fun initialize(target: MessageTarget) { if (this.target == null) { this.target = target; load() } }
    fun text(value: String) { if (!mutable.value.saving) { savedState["message"] = value; savedState["draft_ready"] = true; mutable.update { it.copy(text = value, error = null) } } }
    fun load() {
        val target = target ?: return
        val session = sessions.session.value ?: return
        loadJob?.cancel(); mutable.update { it.copy(loading = true, error = null) }
        loadJob = viewModelScope.launch {
            var body = ""; var error: AppError? = null; var locked = false
            if (session.identity.isGuest) error = AppError.AUTHENTICATION
            if (target.forum && error == null) {
                val response = session.client.awaitTopic(target.parentId)
                error = response.error?.toAppError()
                val level = identities.profile(session.identity.id).first()?.level ?: 0
                locked = response.topic?.locked == true && level < 70
            }
            val sourceId = target.editId ?: target.quoteId
            if (sourceId != null && error == null) {
                if (target.forum) {
                    val response = session.client.awaitReply(sourceId)
                    error = response.error?.toAppError()
                    response.reply?.let {
                        if (it.topicId != target.parentId || target.editId != null && !it.creatorName.equals(session.identity.username, true)) error = AppError.FORBIDDEN
                        body = if (target.quoteId != null) attributedQuote(it.creatorName, it.creatorId, it.body) else it.body
                    }
                } else {
                    val response = session.client.awaitComment(sourceId)
                    error = response.error?.toAppError()
                    response.comment?.let {
                        if (it.postId != target.parentId || target.editId != null && !it.creatorName.equals(session.identity.username, true)) error = AppError.FORBIDDEN
                        body = if (target.quoteId != null) attributedQuote(it.creatorName, it.creatorId, it.body) else it.body
                    }
                }
            }
            if (!sessions.isCurrent(session)) return@launch
            if (savedState.get<Boolean>("draft_ready") != true && error == null) { savedState["message"] = body; savedState["draft_ready"] = true }
            mutable.update { it.copy(text = savedState["message"] ?: "", ready = error == null, loading = false, locked = locked, error = error) }
        }
    }
    fun save() {
        val target = target ?: return
        val session = sessions.session.value ?: return
        val state = mutable.value
        if (!state.ready || state.saving || state.locked || state.text.isBlank() || session.identity.isGuest) return
        mutable.update { it.copy(saving = true, error = null) }
        viewModelScope.launch {
            try {
                val change = if (target.forum) CommunityChange(topicId = target.parentId, replyId = target.editId)
                    else CommunityChange(postId = target.parentId, commentId = target.editId)
                val result = mutations.submit("message:$target", session, target.parentId.takeUnless { target.forum }, change) {
                    if (target.forum) session.client.awaitReplyWrite(target.parentId, target.editId, state.text)
                    else session.client.awaitCommentWrite(target.parentId, target.editId, state.text)
                }
                if (sessions.isCurrent(session)) mutable.update { it.copy(saved = result.error == null, error = result.error?.toAppError()) }
            } finally { mutable.update { it.copy(saving = false) } }
        }
    }
}
