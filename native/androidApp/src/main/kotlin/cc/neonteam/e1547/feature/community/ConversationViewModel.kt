package cc.neonteam.e1547.feature.community

import cc.neonteam.e1547.feature.history.HistoryRepository
import android.net.Uri
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import cc.neonteam.e1547.AppError
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.identity.IdentityRepository
import cc.neonteam.e1547.toAppError
import dagger.hilt.android.lifecycle.HiltViewModel
import e1547.api.*
import javax.inject.Inject
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*

data class ConversationState(val comments: List<ApiComment> = emptyList(), val topics: List<ApiTopic> = emptyList(),
    val replies: List<ApiReply> = emptyList(), val topic: ApiTopic? = null, val loading: Boolean = false, val refreshing: Boolean = false,
    val end: Boolean = false, val error: AppError? = null, val busyVotes: Set<Long> = emptySet(), val filters: ConversationFilters = ConversationFilters())

@OptIn(ExperimentalCoroutinesApi::class)
@HiltViewModel
class ConversationViewModel @Inject constructor(val sessions: ApiSessionProvider, identities: IdentityRepository,
    private val mutations: CommunityMutations, private val history: HistoryRepository) : ViewModel() {
    private val mutable = MutableStateFlow(ConversationState())
    val state = mutable.asStateFlow()
    val preferences = sessions.session.flatMapLatest { session -> session?.let { identities.preferences(it.identity.id) } ?: flowOf(null) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    val profile = sessions.session.flatMapLatest { session -> session?.let { identities.profile(it.identity.id) } ?: flowOf(null) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    private var kind: ConversationKind? = null
    private var id: Long? = null
    private var page = 1
    private var startPage = 1
    private var job: Job? = null
    private var request = 0L
    private val mutableAvatars = MutableStateFlow(AvatarBook())
    /** Authors and avatar posts of every loaded page, fetched once per id for this screen. */
    val avatars = mutableAvatars.asStateFlow()
    private val requestedUsers = mutableSetOf<Long>()
    private val requestedPosts = mutableSetOf<Long>()
    private val avatarJobs = mutableListOf<Job>()
    init {
        viewModelScope.launch { sessions.session.collect {
            job?.cancel()
            avatarJobs.forEach(Job::cancel); avatarJobs.clear()
            requestedUsers.clear(); requestedPosts.clear(); mutableAvatars.value = AvatarBook()
            if (it != null && kind != null) refresh()
        } }
        viewModelScope.launch { mutations.changes.drop(1).filterNotNull().collect { change ->
            val relevant = when (kind) {
                ConversationKind.COMMENTS -> change.postId != null && (id == null || change.postId == id)
                ConversationKind.COMMENT -> change.commentId == id
                ConversationKind.TOPICS -> change.topicId != null
                ConversationKind.TOPIC -> change.topicId == id
                ConversationKind.REPLIES -> change.topicId != null && (id == null || change.topicId == id)
                ConversationKind.REPLY -> change.replyId == id || change.topicId != null && change.topicId == mutable.value.topic?.id
                null -> false
            }
            if (relevant) refresh()
        } }
    }
    fun initialize(kind: ConversationKind, id: Long?, query: Map<String, String> = emptyMap()) {
        if (this.kind != null) return
        this.kind = kind; this.id = id
        startPage = query["page"]?.toIntOrNull()?.coerceAtLeast(1) ?: 1
        mutable.update { it.copy(filters = conversationFilters(kind, id, query)) }
        refresh()
    }
    fun filters(value: ConversationFilters) { mutable.update { it.copy(filters = value) }; startPage = 1; refresh() }
    fun refresh() { page = startPage; load(reset = true) }
    fun more() { if (!mutable.value.loading && !mutable.value.end) load(reset = false) }
    private fun load(reset: Boolean) {
        val kind = kind ?: return
        val session = sessions.session.value ?: return
        job?.cancel()
        val token = ++request
        val nextPage = page
        val filters = mutable.value.filters
        mutable.update { it.copy(loading = true, refreshing = reset, error = null, end = if (reset) false else it.end) }
        job = viewModelScope.launch {
            var comments = emptyList<ApiComment>(); var topics = emptyList<ApiTopic>(); var replies = emptyList<ApiReply>()
            var topic = mutable.value.topic; var error: ApiFailure? = null
            when (kind) {
                ConversationKind.COMMENT -> {
                    val response = session.client.awaitComment(requireNotNull(id)); comments = listOfNotNull(response.comment); error = response.error
                }
                ConversationKind.COMMENTS -> {
                    val response = session.client.awaitComments(nextPage, filters.query(kind, id)); comments = response.comments; error = response.error
                }
                ConversationKind.TOPICS -> {
                    val response = session.client.awaitTopics(nextPage, filters.query(kind, id)); topics = response.topics; error = response.error
                }
                ConversationKind.REPLIES -> {
                    val response = session.client.awaitReplies(nextPage, filters.query(kind, id)); replies = response.replies; error = response.error
                }
                ConversationKind.REPLY -> {
                    val response = session.client.awaitReply(requireNotNull(id)); replies = listOfNotNull(response.reply); error = response.error
                    val reply = response.reply
                    if (reply != null && error == null) {
                        val responseTopic = session.client.awaitTopic(reply.topicId); topic = responseTopic.topic; error = responseTopic.error
                    }
                }
                ConversationKind.TOPIC -> {
                    if (reset || topic == null) {
                        val response = session.client.awaitTopic(requireNotNull(id)); topic = response.topic; error = response.error
                    }
                    if (error == null) {
                        val response = session.client.awaitReplies(nextPage, filters.query(kind, id)); replies = response.replies; error = response.error
                    }
                }
            }
            if (!sessions.isCurrent(session) || token != request) return@launch
            if (error != null) mutable.update { it.copy(loading = false, refreshing = false, error = error.toAppError()) }
            else {
                if (reset && kind == ConversationKind.TOPIC) topic?.let { history.record(session.identity, "/forum_topics/${it.id}", "ITEMS", "TOPICS", it.title, replies.firstOrNull()?.body) }
                if (reset && kind == ConversationKind.TOPICS) history.record(session.identity,
                    "/forum_topics?" + filters.query(kind, id).entries.joinToString("&") { "${Uri.encode(it.key)}=${Uri.encode(it.value)}" }, "SEARCHES", "TOPICS",
                    subtitle = topics.take(5).joinToString("\n") { "* \"${it.title.replace('\"', '\'')}\":/forum_topics/${it.id}" }.ifBlank { null })
                page = nextPage + 1
                mutable.update { old -> old.copy(
                    comments = ((if (reset) emptyList() else old.comments) + comments).distinctBy { it.id },
                    topics = ((if (reset) emptyList() else old.topics) + topics).distinctBy { it.id },
                    replies = ((if (reset) emptyList() else old.replies) + replies).distinctBy { it.id },
                    topic = topic, loading = false, refreshing = false, end = kind in setOf(ConversationKind.COMMENT, ConversationKind.REPLY) || comments.isEmpty() && topics.isEmpty() && replies.isEmpty(), error = null)
                }
                // Every loaded author, so an earlier page's failed lookup is retried with this one.
                mutable.value.let { loaded -> loadAvatars(session, loaded.comments.map(ApiComment::creatorId) + loaded.replies.map(ApiReply::creatorId)) }
            }
        }
    }
    /** One user lookup and one avatar post lookup per loaded page, as the reference's batched avatars. A failed batch is unmarked for the next page or refresh. */
    private fun loadAvatars(session: NativeSession, creatorIds: List<Long>) {
        val ids = CommunityAvatars.missingUsers(creatorIds, requestedUsers)
        if (ids.isEmpty()) return
        requestedUsers += ids
        avatarJobs += viewModelScope.launch {
            for (chunk in ids.chunked(CommunityAvatars.BATCH_LIMIT)) {
                val users = session.client.awaitUsers(1, CommunityAvatars.usersQuery(chunk), chunk.size)
                if (!sessions.isCurrent(session)) return@launch
                // A failed lookup stays a placeholder until the next page or refresh asks again.
                if (users.error != null) { requestedUsers -= chunk.toSet(); continue }
                mutableAvatars.update { it.withUsers(chunk, users.users) }
                val postIds = CommunityAvatars.avatarIds(users.users, requestedPosts)
                requestedPosts += postIds
                for (posts in postIds.chunked(CommunityAvatars.BATCH_LIMIT)) {
                    val response = session.client.awaitPosts(1, posts.size, mapOf("tags" to CommunityAvatars.postsQuery(posts)))
                    if (!sessions.isCurrent(session)) return@launch
                    if (response.error != null) {
                        // Re-asking for the authors (of any batch) is what asks for their avatar posts again.
                        val failed = posts.toSet()
                        requestedPosts -= failed
                        requestedUsers -= mutableAvatars.value.users.values.filter { it.avatarId in failed }.map(ApiUser::id).toSet()
                        continue
                    }
                    mutableAvatars.update { it.withPosts(posts, response.posts) }
                }
            }
        }
    }
    fun vote(comment: ApiComment, score: Int) {
        val session = sessions.session.value ?: return
        if (session.identity.isGuest || comment.id in mutable.value.busyVotes) return
        val old = mutable.value.comments.firstOrNull { it.id == comment.id } ?: comment
        val next = if (old.vote == score) 0 else score
        mutable.update { it.copy(comments = it.comments.map { item -> if (item.id == old.id) old.copy(vote = next, score = old.score + next - (old.vote ?: 0)) else item }, busyVotes = it.busyVotes + old.id, error = null) }
        viewModelScope.launch {
            try {
                val result = mutations.submit("comment-vote:${old.id}", session, change = CommunityChange(postId = old.postId, commentId = old.id)) {
                    val response = session.client.awaitCommentVote(old.id, score)
                    StatusResponse(error = response.error)
                }
                if (sessions.isCurrent(session) && result.error != null) mutable.update { it.copy(
                    comments = it.comments.map { item -> if (item.id == old.id) old else item }, error = result.error?.toAppError()) }
            } finally { if (sessions.isCurrent(session)) mutable.update { it.copy(busyVotes = it.busyVotes - old.id) } }
        }
    }
}
