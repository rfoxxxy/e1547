package cc.neonteam.e1547.feature.posts

import cc.neonteam.e1547.AppError
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.toAppError
import e1547.api.ApiPost
import e1547.api.StatusResponse
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*

data class PostMutationState(val busy: Set<Long> = emptySet(), val errors: Map<Long, AppError> = emptyMap())

/** Application-owned writes survive a screen pop; session replacement cancels and invalidates their results. */
@Singleton
class PostMutations @Inject constructor(private val sessions: ApiSessionProvider, private val posts: PostsRepository, private val writes: PostWriteLocks = PostWriteLocks()) : java.io.Closeable {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val jobs = mutableMapOf<Long, Job>()
    private val mutable = MutableStateFlow(PostMutationState())
    val state = mutable.asStateFlow()
    init {
        scope.launch {
            sessions.session.collect {
                jobs.values.toList().forEach(Job::cancel)
                jobs.clear()
                mutable.value = PostMutationState()
            }
        }
    }
    override fun close() { scope.cancel() }
    fun clearError(id: Long) { mutable.update { it.copy(errors = it.errors - id) } }
    fun favorite(post: ApiPost, upvote: Boolean) = launch(post) { session ->
        val adding = !post.favorited
        writes.run(session.identity.id, post.id) {
            val before = posts.current(session, post)
            val alreadyApplied = before.favoriteStateKnown && before.favorited == adding
            val accepted = alreadyApplied || changeLocked(session, before,
                { it.copy(favorited = adding, favoriteCount = (it.favoriteCount + if (adding) 1 else -1).coerceAtLeast(0)) },
                accepted = { it.copy(favoriteStateKnown = true) }) { session.client.awaitFavorite(post.id, adding) }
            if (accepted && !alreadyApplied && adding && upvote) {
                val favorite = posts.current(session, post)
                // A vote is independent: its failure never rolls back the accepted favorite.
                changeLocked(session, favorite, { vote(it, 1, true) }) { session.client.awaitVote(post.id, 1, true) }
            }
        }
    }
    fun vote(post: ApiPost, score: Int) = launch(post) { session ->
        change(session, posts.current(session, post), { vote(it, score, false) }) { session.client.awaitVote(post.id, score) }
    }
    suspend fun edit(session: NativeSession, post: ApiPost, draft: PostEdit): Boolean {
        val fields = draft.toForm(post) ?: return true
        if (session.identity.isGuest || !sessions.isCurrent(session)) return false
        jobs[post.id]?.join()
        if (!sessions.isCurrent(session)) return false
        mutable.update { it.copy(busy = it.busy + post.id, errors = it.errors - post.id) }
        val task = scope.async(start = CoroutineStart.LAZY) {
            try { change(session, posts.current(session, post), draft::applyTo) { session.client.awaitEdit(post.id, fields) } }
            finally { if (sessions.isCurrent(session)) { jobs.remove(post.id); mutable.update { it.copy(busy = it.busy - post.id) } } }
        }
        jobs[post.id] = task
        task.start()
        return task.await()
    }
    private fun launch(post: ApiPost, block: suspend (NativeSession) -> Unit) {
        val session = sessions.session.value ?: return
        if (session.identity.isGuest || post.id in mutable.value.busy) return
        mutable.update { it.copy(busy = it.busy + post.id, errors = it.errors - post.id) }
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try { block(session) }
            finally {
                if (sessions.isCurrent(session)) { jobs.remove(post.id); mutable.update { it.copy(busy = it.busy - post.id) } }
            }
        }
        jobs[post.id] = job
        job.start()
    }
    private suspend fun change(session: NativeSession, before: ApiPost, transform: (ApiPost) -> ApiPost, write: suspend () -> StatusResponse): Boolean =
        writes.run(session.identity.id, before.id) { changeLocked(session, posts.current(session, before), transform, write = write) }

    private suspend fun changeLocked(session: NativeSession, before: ApiPost, transform: (ApiPost) -> ApiPost,
        accepted: (ApiPost) -> ApiPost = { it }, write: suspend () -> StatusResponse): Boolean {
        if (!sessions.isCurrent(session)) return false
        posts.beginWrite(session, before.id)
        try {
            posts.change(session, before, transform)
            val result = write()
            if (!sessions.isCurrent(session)) return false
            val failure = result.error
            if (failure != null) {
                posts.change(session, before) { before }
                mutable.update { it.copy(errors = it.errors + (before.id to failure.toAppError())) }
                return false
            }
            posts.change(session, before, accepted)
        } finally {
            posts.endWrite(session, before.id)
        }
        reconcile(session, before.id)
        return true
    }
    private suspend fun reconcile(session: NativeSession, id: Long) {
        val version = posts.requestVersion(session)
        val response = session.client.awaitPost(id)
        if (sessions.isCurrent(session)) response.post?.let { posts.acceptRemote(session, listOf(it), version) }
    }
    private fun vote(post: ApiPost, score: Int, replace: Boolean): ApiPost {
        val previous = post.vote ?: 0
        val next = if (!replace && previous == score) 0 else score
        return post.copy(vote = next, score = post.score + next - previous)
    }
}
