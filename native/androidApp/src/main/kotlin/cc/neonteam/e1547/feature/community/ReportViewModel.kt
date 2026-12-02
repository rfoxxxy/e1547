package cc.neonteam.e1547.feature.community

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import cc.neonteam.e1547.AppError
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.identity.IdentityRepository
import cc.neonteam.e1547.core.logs.AppLog
import cc.neonteam.e1547.core.logs.DiagnosticLevel
import cc.neonteam.e1547.feature.posts.PostsRepository
import cc.neonteam.e1547.toAppError
import dagger.hilt.android.lifecycle.HiltViewModel
import e1547.api.ApiPost
import javax.inject.Inject
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.*
import kotlinx.serialization.json.JsonPrimitive

data class ReportState(val preview: String = "", val reason: String = "", val category: Int? = null,
    val flag: String = "", val parent: String = "", val loading: Boolean = false, val ready: Boolean = false,
    val saving: Boolean = false, val saved: Boolean = false, val error: AppError? = null,
    val post: ApiPost? = null, val previewGeneration: Long? = null) {
    fun valid(target: ReportTarget) = ready && !saving && if (target.deletionFlag)
        flag.isNotBlank() && (flag != "inferior" || parent.toLongOrNull()?.let { it > 0 && it != target.id } == true)
        else reason.isNotBlank() && (target.type != "post" || category != null)
}

internal data class ReportRules(val generation: Long, val lines: List<String>?)

@OptIn(ExperimentalCoroutinesApi::class)
@HiltViewModel
class ReportViewModel @Inject constructor(val sessions: ApiSessionProvider, private val mutations: CommunityMutations,
    private val savedState: SavedStateHandle, identities: IdentityRepository, private val posts: PostsRepository) : ViewModel() {
    private val mutable = MutableStateFlow(ReportState(reason = savedState["reason"] ?: "", category = savedState["category"], flag = savedState["flag"] ?: "", parent = savedState["parent"] ?: ""))
    val state = mutable.asStateFlow()
    internal val rules = sessions.session.flatMapLatest { session ->
        if (session == null) flowOf(null) else identities.preferences(session.identity.id).map { ReportRules(session.generation, it?.blacklist?.lines()) }
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    private var target: ReportTarget? = null
    private var job: Job? = null
    init {
        viewModelScope.launch { sessions.session.collect {
            job?.cancel()
            mutable.update { state -> state.copy(post = null, preview = "", previewGeneration = null, ready = false, loading = false) }
            if (it != null && target != null) load()
        } }
        viewModelScope.launch { posts.posts.collect {
            val session = sessions.session.value ?: return@collect
            mutable.update { state ->
                val post = state.post
                if (post == null || state.previewGeneration != session.generation) state else state.copy(post = posts.current(session, post))
            }
        } }
    }
    fun initialize(target: ReportTarget) { if (this.target == null) { this.target = target; load() } }
    fun update(transform: (ReportState) -> ReportState) {
        if (mutable.value.saving) return
        val next = transform(mutable.value).copy(error = null)
        savedState["reason"] = next.reason; savedState["category"] = next.category; savedState["flag"] = next.flag; savedState["parent"] = next.parent
        mutable.value = next
    }
    fun load() {
        val target = target ?: return
        val session = sessions.session.value ?: return
        job?.cancel(); mutable.update { it.copy(loading = true, ready = false, error = null, post = null, preview = "", previewGeneration = null) }
        job = viewModelScope.launch {
            var error: AppError? = null
            var post: ApiPost? = null
            val preview = when (target.type) {
                "post" -> {
                    val version = posts.requestVersion(session)
                    val response = session.client.awaitPost(target.id)
                    error = response.error?.toAppError()
                    val value = response.post
                    if (error == null && value?.id != target.id) error = AppError.NOT_FOUND
                    if (error == null && value != null && sessions.isCurrent(session)) {
                        posts.acceptRemote(session, listOf(value), version)
                        post = posts.current(session, value)
                    }
                    post?.description.orEmpty()
                }
                "comment" -> session.client.awaitComment(target.id).let { error = it.error?.toAppError(); it.comment?.body.orEmpty() }
                "forum" -> session.client.awaitReply(target.id).let { error = it.error?.toAppError(); it.reply?.body.orEmpty() }
                "user" -> session.client.awaitUser(target.id.toString()).let { error = it.error?.toAppError(); it.user?.name.orEmpty() }
                else -> { error = AppError.VALIDATION; "" }
            }
            if (sessions.isCurrent(session)) {
                mutable.update { it.copy(preview = preview, post = post, previewGeneration = session.generation, loading = false, ready = error == null, error = error) }
                AppLog.record(DiagnosticLevel.DEBUG, "Report", "target.loaded", mapOf(
                    "id" to JsonPrimitive(target.id), "type" to JsonPrimitive(target.type), "flag" to JsonPrimitive(target.deletionFlag),
                    "generation" to JsonPrimitive(session.generation), "ready" to JsonPrimitive(error == null)))
            }
        }
    }
    fun save() {
        val target = target ?: return
        val session = sessions.session.value ?: return
        val draft = mutable.value
        if (session.identity.isGuest || !draft.valid(target)) return
        mutable.update { it.copy(saving = true, error = null) }
        viewModelScope.launch {
            try {
                val result = mutations.submit("report:$target", session) {
                    if (target.deletionFlag) session.client.awaitFlag(target.id, draft.flag, draft.parent.toLongOrNull())
                    else session.client.awaitTicket(target.type, target.id, draft.reason, draft.category)
                }
                if (sessions.isCurrent(session)) mutable.update { it.copy(saved = result.error == null, error = result.error?.toAppError()) }
            } finally { mutable.update { it.copy(saving = false) } }
        }
    }
}
