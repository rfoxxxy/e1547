package cc.neonteam.e1547.feature.community

import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.feature.posts.PostsRepository
import e1547.api.StatusResponse
import java.io.Closeable
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*

data class CommunityChange(val postId: Long? = null, val commentId: Long? = null, val topicId: Long? = null, val replyId: Long? = null, val sequence: Long = 0)

/** A navigation pop does not abandon a submitted write; account replacement cancels it. */
@Singleton
class CommunityMutations @Inject constructor(private val sessions: ApiSessionProvider, private val posts: PostsRepository) : Closeable {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val pending = mutableMapOf<String, Deferred<StatusResponse>>()
    private var sequence = 0L
    private val mutableChanges = MutableStateFlow<CommunityChange?>(null)
    val changes = mutableChanges.asStateFlow()
    init { scope.launch { sessions.session.collect { pending.values.toList().forEach(Job::cancel); pending.clear(); mutableChanges.value = null } } }

    suspend fun submit(key: String, session: NativeSession, postId: Long? = null, change: CommunityChange? = null, write: suspend () -> StatusResponse): StatusResponse {
        check(sessions.isCurrent(session) && !session.identity.isGuest)
        // A later screen may submit a different draft to the same target. Serialize it;
        // returning the earlier result would silently discard that new user action.
        pending[key]?.join()
        if (!sessions.isCurrent(session)) throw CancellationException()
        val task = scope.async(start = CoroutineStart.LAZY) {
            try {
                val response = write()
                if (!sessions.isCurrent(session)) throw CancellationException()
                if (response.error == null) {
                    if (change != null) mutableChanges.value = change.copy(sequence = ++sequence)
                    if (postId != null) {
                        val clock = posts.requestVersion(session)
                        val post = session.client.awaitPost(postId).post
                        if (sessions.isCurrent(session) && post != null) posts.acceptRemote(session, listOf(post), clock)
                    }
                }
                response
            } finally { if (sessions.isCurrent(session)) pending.remove(key) }
        }
        pending[key] = task; task.start()
        return task.await()
    }
    override fun close() { scope.cancel() }
}
