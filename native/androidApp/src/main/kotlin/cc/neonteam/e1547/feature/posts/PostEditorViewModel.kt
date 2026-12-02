package cc.neonteam.e1547.feature.posts

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import cc.neonteam.e1547.AppError
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.toAppError
import dagger.hilt.android.lifecycle.HiltViewModel
import e1547.api.ApiPost
import e1547.api.ApiTag
import e1547.api.ApiTagPreview
import javax.inject.Inject
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.launch

data class PostEditDraft(val tags: String = "", val rating: String = "s", val description: String = "", val sources: String = "", val parent: String = "", val reason: String = "") {
    val validParent get() = parent.isBlank() || parent.trim().toLongOrNull()?.let { it > 0 } == true
    fun edit() = PostEdit(tags.split(Regex("\\s+")).filter(String::isNotBlank), rating, description,
        sources.lines().filter(String::isNotBlank), parent.trim().toLongOrNull(), reason)
}
data class PostEditorState(val base: ApiPost? = null, val draft: PostEditDraft = PostEditDraft(), val loading: Boolean = false,
    val saving: Boolean = false, val error: AppError? = null, val saved: Boolean = false)
data class TagPreviewState(val tags: List<ApiTagPreview> = emptyList(), val loading: Boolean = false, val error: AppError? = null)

@HiltViewModel
class PostEditorViewModel @Inject constructor(val sessions: ApiSessionProvider, private val posts: PostsRepository,
    private val mutations: PostMutations, private val savedState: SavedStateHandle) : ViewModel() {
    private val mutable = MutableStateFlow(PostEditorState())
    val state = mutable.asStateFlow()
    private val mutableTags = MutableStateFlow(TagPreviewState())
    val tags = mutableTags.asStateFlow()
    private val mutableSuggestions = MutableStateFlow<List<ApiTag>>(emptyList())
    val suggestions = mutableSuggestions.asStateFlow()
    private var tagJob: Job? = null
    private var completionJob: Job? = null
    private var loadJob: Job? = null
    private var id = 0L
    init { viewModelScope.launch { sessions.session.collect {
        loadJob?.cancel(); tagJob?.cancel(); completionJob?.cancel()
        if (it != null && id > 0) load()
    } } }
    fun initialize(postId: Long) { if (id == 0L) { id = postId; load() } }
    fun load() {
        val session = sessions.session.value ?: return
        loadJob?.cancel()
        mutable.update { it.copy(loading = true, error = null) }
        loadJob = viewModelScope.launch {
            val version = posts.requestVersion(session)
            val response = session.client.awaitPost(id)
            if (!sessions.isCurrent(session)) return@launch
            val post = response.post
            if (post == null) { mutable.update { it.copy(loading = false, error = response.error?.toAppError()) }; return@launch }
            posts.acceptRemote(session, listOf(post), version)
            val base = posts.current(session, post)
            val draft = if (savedState.get<Boolean>("draft_ready") == true) PostEditDraft(
                savedState["tags"] ?: "", savedState["rating"] ?: "s", savedState["description"] ?: "",
                savedState["sources"] ?: "", savedState["parent"] ?: "", savedState["reason"] ?: "")
                else PostEditDraft(base.tags.values.flatten().joinToString(" "), base.rating, base.description, base.sources.joinToString("\n"), base.parentId?.toString().orEmpty())
            mutable.value = PostEditorState(base, draft)
        }
    }
    fun update(transform: (PostEditDraft) -> PostEditDraft) {
        if (mutable.value.saving || mutable.value.base == null) return
        val draft = transform(mutable.value.draft)
        savedState["draft_ready"] = true
        savedState["tags"] = draft.tags; savedState["rating"] = draft.rating; savedState["description"] = draft.description
        savedState["sources"] = draft.sources; savedState["parent"] = draft.parent; savedState["reason"] = draft.reason
        mutable.update { it.copy(draft = draft, error = null) }
    }
    fun previewTags() {
        val session = sessions.session.value ?: return
        val text = mutable.value.draft.tags
        tagJob?.cancel()
        mutableTags.value = TagPreviewState(loading = true)
        tagJob = viewModelScope.launch {
            val response = session.client.awaitTagPreview(text)
            if (sessions.isCurrent(session) && mutable.value.draft.tags == text) mutableTags.value = TagPreviewState(response.tags, error = response.error?.toAppError())
        }
    }
    fun autocomplete(text: String, cursor: Int) {
        completionJob?.cancel()
        val token = SearchCompletion.token(text, cursor).text
        if (token.isBlank() || ':' in token) { mutableSuggestions.value = emptyList(); return }
        val session = sessions.session.value ?: return
        completionJob = viewModelScope.launch {
            delay(250)
            val response = session.client.awaitAutocomplete(token)
            if (sessions.isCurrent(session) && mutable.value.draft.tags == text) mutableSuggestions.value = response.tags
        }
    }
    fun save() {
        val current = mutable.value
        val post = current.base ?: return
        val session = sessions.session.value ?: return
        if (current.saving || !current.draft.validParent || session.identity.isGuest) return
        mutable.update { it.copy(saving = true, error = null) }
        viewModelScope.launch {
            try {
                val success = mutations.edit(session, post, current.draft.edit())
                if (sessions.isCurrent(session)) mutable.update { it.copy(saved = success, error = if (success) null else mutations.state.value.errors[post.id]) }
            } finally { mutable.update { it.copy(saving = false) } }
        }
    }
}
