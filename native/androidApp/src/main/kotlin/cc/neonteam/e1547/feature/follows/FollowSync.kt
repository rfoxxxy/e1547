package cc.neonteam.e1547.feature.follows

import android.os.SystemClock
import cc.neonteam.e1547.AppError
import cc.neonteam.e1547.toAppError
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.identity.IdentityRepository
import cc.neonteam.e1547.core.logs.AppLog
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.blacklist.BlacklistMatcher
import cc.neonteam.e1547.feature.posts.ApiRequestException
import cc.neonteam.e1547.feature.posts.blacklistProjection
import e1547.api.*
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

private data class SyncUpdate(val expected: SavedExpressionRecord, val posts: List<ApiPost>, val alias: String? = expected.alias, val title: String? = expected.title, val type: SavedExpressionType = expected.type)

data class FollowSyncState(val running: Boolean = false, val completed: Int = 0, val total: Int = 0, val error: AppError? = null)

@Singleton
class FollowSync @Inject constructor(private val database: AppDatabase, private val identities: IdentityRepository) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val mutex = Mutex()
    private val jobs = mutableMapOf<String, Job>()
    private val requested = mutableSetOf<String>()
    private val activeJobs = java.util.concurrent.ConcurrentHashMap<String, Job>()
    private val mutable = MutableStateFlow<Map<String, FollowSyncState>>(emptyMap())
    val state = mutable.asStateFlow()
    @Synchronized fun start(identityId: String, force: Boolean = false) {
        if (jobs[identityId]?.isActive == true) {
            if (!force) { requested.add(identityId); return }
            cancel(identityId)
        } else if (force) activeJobs[identityId]?.cancel()
        val job = scope.launch(start = CoroutineStart.LAZY) { runCatching { refresh(identityId, force) } }
        jobs[identityId] = job
        job.invokeOnCompletion {
            synchronized(this) {
                if (jobs[identityId] === job) {
                    jobs.remove(identityId)
                    if (requested.remove(identityId)) start(identityId)
                }
            }
        }
        job.start()
    }
    @Synchronized fun cancel(identityId: String) {
        requested.remove(identityId)
        jobs[identityId]?.cancel()
        activeJobs[identityId]?.cancel()
    }
    @Synchronized fun restart(identityId: String) { cancel(identityId); start(identityId) }
    private fun update(id: String, value: FollowSyncState) { mutable.update { it + (id to value) } }
    suspend fun all() {
        var failure: Exception? = null
        database.identities().summaries().forEach {
            try { refresh(it.id) } catch (error: Exception) {
                if (error is CancellationException) currentCoroutineContext().ensureActive() else failure = error
            }
        }
        failure?.let { throw it }
    }

    suspend fun refresh(identityId: String, force: Boolean = false) = mutex.withLock { coroutineScope {
        val identity = database.identities().summaries().firstOrNull { it.id == identityId } ?: return@coroutineScope
        val activeJob = currentCoroutineContext().job
        activeJobs[identityId] = activeJob
        val dao = database.savedExpressions()
        var progress = FollowSyncState(running = true)
        update(identityId, progress)
        var client: ApiClient? = null
        try {
            client = ApiClient(ApiSessionProvider.config(identity.host, identity.username, identities.secrets(identityId)))
            if (force) dao.force(identityId)
            val due = dao.all(identityId).filter { FollowRules.due(it, System.currentTimeMillis()) }
            progress = progress.copy(total = due.size); update(identityId, progress)
            val pending = due.toMutableList()
            while (pending.isNotEmpty()) {
                currentCoroutineContext().ensureActive()
                if (database.identities().identity(identityId)?.revision != identity.revision) throw CancellationException("Identity changed")
                val singles = pending.filter { FollowRules.isSingle(it.expression) }.take(40)
                val updates: List<SyncUpdate> = if (singles.isNotEmpty()) {
                    val limit = singles.size * 5
                    val response = paced { client.awaitPosts(1, limit, mapOf("tags" to singles.joinToString(" ") { "~${it.expression}" })) }
                    response.error?.let { throw ApiRequestException(it) }
                    var assigned = singles.associateWith { follow -> response.posts.filter { FollowRules.matches(it, follow.alias ?: follow.expression) } }
                    val aliases = mutableMapOf<Long, String?>()
                    fun leftovers() = response.posts.any { post -> assigned.values.none { posts -> posts.any { it.id == post.id } } }
                    if (leftovers()) for ((follow, posts) in assigned.toMap()) {
                        if (posts.isNotEmpty()) continue
                        val result = paced { client.awaitAliases(follow.expression) }
                        result.error?.let { throw ApiRequestException(it) }
                        val alias = result.aliases.firstOrNull { it.status != "deleted" }?.consequentName
                        aliases[follow.id] = alias
                        assigned = assigned + (follow to response.posts.filter { FollowRules.matches(it, alias ?: follow.expression) })
                        if (!leftovers()) break
                    }
                    assigned.mapNotNull { (follow, posts) ->
                        if (!FollowRules.complete(follow, posts, response.rawCount, limit)) null
                        else SyncUpdate(follow, posts, alias = if (aliases.containsKey(follow.id)) aliases[follow.id] else follow.alias)
                    }
                } else {
                    val follow = pending.first()
                    val response = paced { client.awaitPosts(1, 5, mapOf("tags" to follow.expression)) }
                    response.error?.let { throw ApiRequestException(it) }
                    var next = follow
                    val poolId = Regex("^pool:(\\d+)$").matchEntire(follow.expression)?.groupValues?.get(1)?.toLongOrNull()
                    if (follow.title == null && poolId != null) {
                        val pool = paced { client.awaitPool(poolId) }
                        when {
                            pool.error?.kind == ApiErrorKind.NOT_FOUND -> next = next.copy(type = SavedExpressionType.BOOKMARK)
                            pool.error != null -> throw ApiRequestException(requireNotNull(pool.error))
                            pool.pool != null -> next = next.copy(title = requireNotNull(pool.pool).name.replace('_', ' '),
                                type = if (requireNotNull(pool.pool).active) next.type else SavedExpressionType.BOOKMARK)
                        }
                    }
                    listOf(SyncUpdate(follow, response.posts, title = next.title, type = next.type))
                }
                if (updates.isEmpty()) throw ApiRequestException(ApiFailure(ApiErrorKind.INVALID_RESPONSE, null, "Follow sync made no progress"))
                for (change in updates) {
                    while (true) {
                        currentCoroutineContext().ensureActive()
                        if (database.identities().identity(identityId)?.revision != identity.revision) throw CancellationException("Identity changed")
                        val current = dao.findId(identityId, change.expected.id) ?: break
                        if (current.expression != change.expected.expression || current.type != change.expected.type) break
                        val preferences = identities.currentPreferences(identityId) ?: throw CancellationException("Identity removed")
                        val visible = change.posts.filterNot { BlacklistMatcher.denies(it.blacklistProjection(), preferences.blacklist.lines()) }
                        val next = FollowRules.merge(current.copy(alias = change.alias, title = current.title ?: change.title, type = change.type), visible, System.currentTimeMillis())
                        // Rebase against visits during the request; blacklist CAS fences a concurrent local edit.
                        if (dao.commit(current, next, identity.revision, preferences.blacklist)) break
                    }
                    pending.removeAll { it.id == change.expected.id }
                    progress = progress.copy(completed = progress.completed + 1); update(identityId, progress)
                }
            }
            update(identityId, progress.copy(running = false))
        } catch (error: Exception) {
            update(identityId, progress.copy(running = false, error = if (error is CancellationException) null else
                (error as? ApiRequestException)?.failure?.toAppError() ?: AppError.STORAGE))
            if (error !is CancellationException) AppLog.failure("follow_sync", (error as? ApiRequestException)?.failure?.kind?.name ?: "STORAGE")
            throw error
        } finally { client?.close(); activeJobs.remove(identityId, activeJob) }
    } }
    private suspend fun <T> paced(block: suspend () -> T): T {
        val started = SystemClock.elapsedRealtime()
        val result = block()
        delay((500 - (SystemClock.elapsedRealtime() - started)).coerceAtLeast(0))
        currentCoroutineContext().ensureActive()
        return result
    }
}

private suspend fun ApiClient.awaitAliases(expression: String): TagAliasesResponse = awaitApi {
    fetchTagAliases(1, 100, mapOf("search[antecedent_name]" to expression), it)
}
