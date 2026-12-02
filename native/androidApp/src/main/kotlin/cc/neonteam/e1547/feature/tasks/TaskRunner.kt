package cc.neonteam.e1547.feature.tasks

import androidx.room3.withWriteTransaction
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.files.*
import cc.neonteam.e1547.core.identity.IdentityRepository
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.posts.*
import e1547.api.*
import java.util.concurrent.ConcurrentHashMap
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** A single WorkManager drain owns four transfer lanes and one serialized remote-mutation lane. */
@Singleton
class TaskRunner @Inject constructor(
    private val database: AppDatabase, private val identities: IdentityRepository, private val globals: GlobalPreferences,
    private val downloads: DownloadService, private val exporter: MediaExporter, private val writes: PostWriteLocks,
    private val sessions: ApiSessionProvider, private val posts: PostsRepository,
) {
    private val dao get() = database.tasks()
    private val drainMutex = Mutex()
    @Volatile private var paused = false
    suspend fun <T> maintenance(block: suspend () -> T): T {
        paused = true
        active.values.forEach { it.cancel() }
        try { return drainMutex.withLock { block() } } finally { paused = false }
    }
    private val active = ConcurrentHashMap<Long, Job>()
    suspend fun awaitStopped(id: Long) { active[id]?.join() }
    fun cancel(id: Long) { active[id]?.cancel() }
    fun cancelAll(ids: List<Long>) { ids.forEach(::cancel) }

    suspend fun hasWork() = dao.workCount() > 0
    suspend fun initialize() {
        if (!drainMutex.tryLock()) return
        try { prepareLocalState() } finally { drainMutex.unlock() }
    }
    private suspend fun prepareLocalState() {
        // No mutation whose request may have left the process is automatically replayed.
        dao.interrupted().filter { it.status == TaskStatus.RUNNING && it.action == TaskAction.DOWNLOAD }.forEach {
            try { withContext(Dispatchers.IO) { exporter.cleanup(it) }; downloads.remove(it.id) }
            catch (error: Exception) { if (error is CancellationException) throw error; it.workToken?.let { token -> dao.cleanupBlocked(it.id, token) } }
        }
        dao.recover()
        dao.cleanupCandidates().forEach { row ->
            try { withContext(Dispatchers.IO) { exporter.cleanup(row) }; row.workToken?.let { dao.cleaned(row.id, it) }; downloads.remove(row.id) }
            catch (error: Exception) { if (error is CancellationException) throw error; row.workToken?.let { dao.cleanupBlocked(row.id, it) } }
        }
        recoverFiles()
        database.identities().summaries().forEach { dao.sweep(it.id, System.currentTimeMillis() - 7 * DAY, System.currentTimeMillis() - DAY) }
    }
    suspend fun drain() = drainMutex.withLock {
        prepareLocalState()
        supervisorScope {
            val watcher = launch {
                dao.observeActive().collect { rows ->
                    val alive = rows.mapTo(mutableSetOf()) { it.id }
                    active.forEach { (id, job) -> if (id !in alive && dao.find(id)?.active != true) job.cancel() }
                }
            }
            try {
                (List(4) { launch { lane(download = true) } } + launch { lane(download = false) }).joinAll()
            } finally { watcher.cancelAndJoin() }
        }
    }
    private suspend fun lane(download: Boolean) {
        while (currentCoroutineContext().isActive && !paused) {
            val task = dao.claimNext(download) ?: return
            supervisorScope {
                val job = launch(start = CoroutineStart.LAZY) { execute(task) }
                active[task.id] = job
                try { job.start(); job.join() } finally { active.remove(task.id, job) }
            }
        }
    }
    private suspend fun owner(task: TaskRecord): IdentitySummary {
        val row = database.identities().identity(task.identityId) ?: throw TaskException(TaskError.OWNER_CHANGED)
        if (row.host != task.ownerHost || row.username != task.ownerUsername) throw TaskException(TaskError.OWNER_CHANGED)
        return IdentitySummary(row.id, row.host, row.username, row.revision)
    }
    private suspend fun current(task: TaskRecord, owner: IdentitySummary) {
        currentCoroutineContext().ensureActive()
        if (database.identities().identity(owner.id)?.revision != owner.revision) throw TaskException(TaskError.OWNER_CHANGED)
        val row = dao.find(task.id)
        if (row?.status != TaskStatus.RUNNING || row.workToken != task.workToken) throw CancellationException("Task is no longer running")
    }
    private suspend fun execute(task: TaskRecord) {
        val token = requireNotNull(task.workToken)
        var client: ApiClient? = null
        var ownedStage: TaskRecord? = null
        try {
            val identity = owner(task)
            val credentials = identities.secrets(identity.id)
            if (!identity.isGuest && credentials.apiKey.isNullOrBlank()) throw TaskException(TaskError.AUTHENTICATION)
            val config = ApiSessionProvider.config(identity.host, identity.username, credentials)
            current(task, identity)
            coroutineScope {
                val worker = currentCoroutineContext().job
                val ownerWatch = launch {
                    identities.identities.collect { rows ->
                        if (rows.none { it.id == identity.id && it.revision == identity.revision }) worker.cancel(CancellationException("Identity changed"))
                    }
                }
                try {
                    if (task.action == TaskAction.DOWNLOAD) download(task, identity, config) { ownedStage = it }
                    else {
                        if (identity.isGuest) throw TaskException(TaskError.AUTHENTICATION)
                        client = ApiClient(config)
                        writes.run(identity.id, task.postId) { mutate(task, identity, requireNotNull(client)) }
                    }
                } finally { ownerWatch.cancelAndJoin() }
            }
        } catch (error: Exception) {
            withContext(NonCancellable) {
                val row = dao.find(task.id)
                val uncertain = row?.status == TaskStatus.PUBLISHING || row?.remoteAttempted == true && row.remoteApplied == null
                val reason = when (error) {
                    is TaskException -> error.reason
                    is ApiRequestException -> error.failure.taskError()
                    is SecurityException -> TaskError.PERMISSION
                    is CancellationException -> if (uncertain) TaskError.UNKNOWN_RESULT else TaskError.INTERRUPTED
                    is java.io.IOException -> TaskError.NETWORK
                    else -> TaskError.STORAGE
                }
                cc.neonteam.e1547.core.logs.AppLog.failure("task_${task.action.name.lowercase()}", reason.name)
                if (row?.status == TaskStatus.RUNNING && row.remoteApplied == true) dao.complete(task.id, token, System.currentTimeMillis(), applied = true)
                else dao.fail(task.id, token, if (uncertain) TaskStatus.UNCERTAIN else TaskStatus.FAILED, reason, System.currentTimeMillis(), row?.remoteApplied)
            }
            if (error is CancellationException) throw error
        } finally {
            client?.close()
            withContext(NonCancellable + Dispatchers.IO) {
                val row = dao.find(task.id)
                if (task.action == TaskAction.DOWNLOAD && row?.status !in setOf(TaskStatus.UNCERTAIN, TaskStatus.PUBLISHING)) {
                    (row ?: ownedStage)?.let { runCatching { exporter.cleanup(it) } }
                    runCatching { finishArtifact(token) }
                    downloads.remove(task.id)
                }
            }
        }
    }
    private suspend fun download(task: TaskRecord, identity: IdentitySummary, config: ApiSessionConfig, onStage: (TaskRecord) -> Unit) {
        val directory = globals.settings.first().downloadDirectory
        if (!exporter.hasGrant(directory)) throw TaskException(TaskError.FOLDER_REQUIRED)
        val token = requireNotNull(task.workToken)
        val restored = if (task.fileUrl == null) {
            val client = ApiClient(config)
            val result = try { client.awaitPost(task.postId) } finally { client.close() }
            result.error?.let { throw ApiRequestException(it) }
            val post = result.post ?: throw TaskException(TaskError.INVALID_RESPONSE)
            current(task, identity)
            val updated = task.copy(fileUrl = post.fileUrl, previewUrl = post.previewUrl, fileName = DownloadNames.forPost(post))
            dao.media(task.id, token, updated.fileUrl, updated.previewUrl, updated.fileName)
            updated
        } else task
        if (restored.fileName.isNullOrBlank()) throw TaskException(TaskError.INVALID_FILE)
        val file = downloads.fetch(restored, config) { done, total -> current(task, identity); dao.progress(task.id, token, done, total) }
        current(task, identity)
        if (!dao.prepareStage(task.id, token, requireNotNull(directory), file.sha256)) throw CancellationException("Task canceled before staging")
        exporter.stage(restored, file.file, directory) { uri ->
            current(task, identity)
            (dao.staged(task.id, token, directory, uri.toString(), file.sha256) == 1).also { if (it) onStage(restored.copy(directoryUri = directory, temporaryUri = uri.toString(), sha256 = file.sha256)) }
        }
        current(task, identity)
        if (dao.publishing(task.id, token) != 1) throw CancellationException("Task canceled before publication")
        var published: PublishedFile? = null
        val completed = withContext(NonCancellable + Dispatchers.IO) {
            dao.publish(task.id, token, identity.revision, System.currentTimeMillis()) { row ->
                exporter.publish(row).also { published = it }.uri.toString()
            }
        }
        if (!completed) throw TaskException(TaskError.OWNER_CHANGED)
        published?.let { withContext(NonCancellable + Dispatchers.IO) { exporter.finish(task, it) } }
    }
    private suspend fun mutate(task: TaskRecord, identity: IdentitySummary, client: ApiClient) {
        current(task, identity)
        val raw = client.awaitPost(task.postId)
        raw.error?.let { throw ApiRequestException(it) }
        val post = raw.post ?: throw TaskException(TaskError.INVALID_RESPONSE)
        current(task, identity)
        if (!post.favoriteStateKnown) {
            dao.fail(task.id, requireNotNull(task.workToken), TaskStatus.UNCERTAIN, TaskError.UNKNOWN_RESULT, System.currentTimeMillis())
            return
        }
        val desired = task.action == TaskAction.FAVORITE
        val token = requireNotNull(task.workToken)
        if (post.favorited == desired) {
            publishFavorite(identity, post, desired)
            dao.complete(task.id, token, System.currentTimeMillis(), applied = true)
            return
        }
        if (dao.attempted(task.id, token) != 1) throw CancellationException("Task canceled before request")
        val response = client.awaitFavorite(task.postId, desired)
        response.error?.let { failure ->
            // A server or transport failure can follow a committed write. Never guess from the display fallback.
            if (failure.kind in setOf(ApiErrorKind.TRANSPORT, ApiErrorKind.CANCELLED, ApiErrorKind.CLOSED, ApiErrorKind.INVALID_RESPONSE) || (failure.statusCode ?: 0) >= 500) {
                dao.fail(task.id, token, TaskStatus.UNCERTAIN, failure.taskError(), System.currentTimeMillis())
            } else dao.fail(task.id, token, TaskStatus.FAILED, failure.taskError(), System.currentTimeMillis(), applied = false)
            return
        }
        withContext(NonCancellable) { dao.accepted(task.id, token) }
        publishFavorite(identity, post, desired)
        current(task, identity)
        if (desired && task.upvoteAfterFavorite) {
            // Independent best effort; no replay after an uncertain outcome or process restart.
            client.awaitVote(task.postId, 1, true)
            current(task, identity)
        }
        dao.complete(task.id, token, System.currentTimeMillis(), applied = true)
    }
    private fun publishFavorite(owner: IdentitySummary, raw: ApiPost, desired: Boolean) = synchronized(sessions) {
        val session = sessions.session.value?.takeIf { it.identity.id == owner.id && it.identity.revision == owner.revision } ?: return@synchronized
        posts.change(session, raw) { value -> value.copy(favorited = desired, favoriteStateKnown = true,
            favoriteCount = (value.favoriteCount + if (value.favorited == desired) 0 else if (desired) 1 else -1).coerceAtLeast(0)) }
    }
    /** Cleanup never promotes a staged download. Its journal survives task/account deletion and restore. */
    suspend fun recoverFiles() {
        database.fileArtifacts().all().forEach { artifact ->
            if (active[artifact.taskId]?.isActive != true) try { finishArtifact(artifact.token) }
            catch (error: Exception) { if (error is CancellationException) throw error }
        }
    }
    private suspend fun finishArtifact(token: String) {
        val artifacts = database.fileArtifacts()
        val artifact = artifacts.find(token) ?: return
        val proof = if (artifact.phase == FileArtifactPhase.PUBLISHING) exporter.inspectRecovery(artifact) else null
        currentCoroutineContext().ensureActive()
        withContext(NonCancellable + Dispatchers.IO) {
            database.withWriteTransaction {
                if (artifacts.find(token) != artifact) return@withWriteTransaction
                val row = dao.find(artifact.taskId)?.takeIf { it.workToken == artifact.token }
                when (artifact.phase) {
                    FileArtifactPhase.STAGED -> exporter.cleanup(artifact)
                    FileArtifactPhase.COMPLETED -> exporter.finishArtifact(artifact)
                    FileArtifactPhase.PUBLISHING -> {
                        val uri = exporter.applyRecovery(artifact, requireNotNull(proof))
                        if (row != null && !row.active) {
                            if (uri != null) dao.recoveredOutput(row.id, uri.toString())
                            val status = if (row.status == TaskStatus.CANCELED) TaskStatus.CANCELED else if (uri != null) TaskStatus.COMPLETED else TaskStatus.FAILED
                            dao.reconciled(row.identityId, row.id, status, null,
                                if (uri == null && status != TaskStatus.CANCELED) row.error?.takeUnless { it == TaskError.UNKNOWN_RESULT } ?: TaskError.INTERRUPTED else null,
                                System.currentTimeMillis())
                        }
                    }
                }
                artifacts.remove(token)
                dao.cleaned(artifact.taskId, token)
            }
            downloads.remove(artifact.taskId)
        }
    }

    /** An explicit readback can establish completion or expose a separate Retry; it never writes. */
    suspend fun reconcile(identityId: String, id: Long) {
        val task = dao.find(id)?.takeIf { it.identityId == identityId && it.needsReconciliation } ?: return
        val identity = owner(task)
        if (task.action == TaskAction.DOWNLOAD) {
            val proof = exporter.inspectRecovery(task)
            currentCoroutineContext().ensureActive()
            withContext(NonCancellable + Dispatchers.IO) {
                database.withWriteTransaction {
                    if (database.identities().identity(identityId)?.revision != identity.revision || dao.find(id) != task) throw TaskException(TaskError.OWNER_CHANGED)
                    val uri = exporter.applyRecovery(task, proof)
                    task.workToken?.let { database.fileArtifacts().remove(it) }
                    if (uri != null) dao.recoveredOutput(id, uri.toString())
                    dao.reconciled(identityId, id, if (uri != null) TaskStatus.COMPLETED else TaskStatus.FAILED, null,
                        if (uri == null) TaskError.INTERRUPTED else null, System.currentTimeMillis())
                }
            }
            return
        }
        writes.run(identityId, task.postId) {
            val credentials = identities.secrets(identityId)
            if (!identity.isGuest && credentials.apiKey.isNullOrBlank()) throw TaskException(TaskError.AUTHENTICATION)
            val client = ApiClient(ApiSessionProvider.config(identity.host, identity.username, credentials))
            try {
                val result = client.awaitPost(task.postId)
                result.error?.let { throw ApiRequestException(it) }
                val raw = result.post ?: throw TaskException(TaskError.INVALID_RESPONSE)
                if (database.identities().identity(identityId)?.revision != identity.revision) throw TaskException(TaskError.OWNER_CHANGED)
                if (!raw.favoriteStateKnown) throw TaskException(TaskError.UNKNOWN_RESULT)
                val achieved = raw.favorited == (task.action == TaskAction.FAVORITE)
                val status = if (task.status == TaskStatus.CANCELED) TaskStatus.CANCELED else if (achieved) TaskStatus.COMPLETED else TaskStatus.FAILED
                dao.reconciled(identityId, id, status, achieved, if (achieved) null else TaskError.INTERRUPTED, System.currentTimeMillis())
                publishFavorite(identity, raw, raw.favorited)
            } finally { client.close() }
        }
    }
    companion object { private const val DAY = 86_400_000L }
}
