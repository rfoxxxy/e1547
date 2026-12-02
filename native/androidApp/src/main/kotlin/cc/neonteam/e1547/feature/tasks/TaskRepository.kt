package cc.neonteam.e1547.feature.tasks

import android.net.Uri
import cc.neonteam.e1547.core.files.*
import cc.neonteam.e1547.core.storage.*
import e1547.api.ApiPost
import java.util.UUID
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*

data class FolderRequest(val identityId: String, val ids: List<Long>)

@Singleton
class TaskRepository @Inject constructor(private val database: AppDatabase, private val globals: GlobalPreferences,
    private val exporter: MediaExporter, private val runner: TaskRunner, private val scheduler: TaskScheduler) {
    private val dao get() = database.tasks()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    val error = MutableStateFlow<TaskError?>(null)
    fun submit(identity: IdentitySummary, posts: List<ApiPost>, action: TaskAction?) {
        val snapshot = posts.toList()
        error.value = null
        scope.launch {
            try { if (action == null) favoriteSelection(identity, snapshot) else enqueue(identity, snapshot, action) }
            catch (failure: Exception) { if (failure is CancellationException) throw failure; error.value = (failure as? TaskException)?.reason ?: TaskError.STORAGE }
        }
    }
    val folderRequest = MutableStateFlow<FolderRequest?>(null)
    suspend fun directoryName(uri: String): String? = exporter.directoryName(uri)
    fun observe(identityId: String) = dao.observe(identityId)
    fun start() { scope.launch {
        try { runner.initialize(); scheduler.enqueue() }
        catch (failure: Exception) { if (failure is CancellationException) throw failure; error.value = TaskError.STORAGE }
    } }
    suspend fun enqueue(identity: IdentitySummary, posts: List<ApiPost>, action: TaskAction): List<Long> {
        val owner = database.identities().identity(identity.id) ?: throw TaskException(TaskError.OWNER_CHANGED)
        if (owner.host != identity.host || owner.username != identity.username) throw TaskException(TaskError.OWNER_CHANGED)
        if (action != TaskAction.DOWNLOAD && identity.isGuest) throw TaskException(TaskError.AUTHENTICATION)
        val settings = globals.settings.first()
        val folderAvailable = exporter.hasGrant(settings.downloadDirectory)
        val now = System.currentTimeMillis()
        val batch = dao.all(identity.id).firstOrNull { it.active }?.batchId ?: UUID.randomUUID().toString()
        val ids = dao.enqueue(posts.distinctBy { it.id }.map { post -> TaskRecord(identityId = identity.id, ownerHost = identity.host,
            ownerUsername = identity.username, action = action, postId = post.id, createdAt = now, batchId = batch,
            status = if (action == TaskAction.DOWNLOAD && !folderAvailable) TaskStatus.WAITING_FOLDER else TaskStatus.PENDING,
            previewUrl = post.previewUrl, fileUrl = post.fileUrl, fileName = DownloadNames.forPost(post), upvoteAfterFavorite = settings.upvoteFavorites) })
        // A download that joined a lane still waiting for a folder asks again too: the picker
        // that set the lane waiting may have died with the process, leaving no request behind.
        if (action == TaskAction.DOWNLOAD && !folderAvailable && (ids.isNotEmpty() || dao.all(identity.id).any { it.status == TaskStatus.WAITING_FOLDER }))
            requestFolder(identity.id)
        scheduler.enqueue()
        return ids
    }
    suspend fun favoriteSelection(identity: IdentitySummary, posts: List<ApiPost>) {
        val remove = posts.isNotEmpty() && posts.all { it.favorited }
        enqueue(identity, if (remove) posts.filter { it.favorited } else posts.filterNot { it.favorited }, if (remove) TaskAction.UNFAVORITE else TaskAction.FAVORITE)
    }
    suspend fun requestFolder(identityId: String) {
        if (folderRequest.value != null) return
        folderRequest.compareAndSet(null, FolderRequest(identityId, dao.all(identityId).filter { it.status == TaskStatus.WAITING_FOLDER }.map { it.id }))
    }
    fun folderResult(request: FolderRequest, uri: Uri?) {
        // Own the completion independently of the picker composable or current account.
        scope.launch {
            try {
                if (uri == null) dao.folderCanceled(request.identityId, request.ids, System.currentTimeMillis())
                else {
                    val directory = exporter.acceptDirectory(uri)
                    globals.downloadDirectory(directory)
                    // One app-wide grant also resolves waiting tasks enqueued while this picker was open.
                    database.identities().summaries().forEach { owner ->
                        dao.folderReady(owner.id, dao.all(owner.id).filter { it.status == TaskStatus.WAITING_FOLDER }.map { it.id })
                    }
                    runner.initialize()
                    scheduler.enqueue()
                }
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                dao.folderCanceled(request.identityId, request.ids, System.currentTimeMillis())
            } finally { folderRequest.compareAndSet(request, null) }
        }
    }
    suspend fun cancel(identityId: String, id: Long) { if (dao.cancel(identityId, id, System.currentTimeMillis()) == 1) runner.cancel(id) }
    suspend fun cancelAll(identityId: String) {
        val ids = dao.all(identityId).filter { it.active && it.status != TaskStatus.PUBLISHING }.map { it.id }
        dao.cancelAll(identityId, System.currentTimeMillis()); runner.cancelAll(ids)
    }
    suspend fun retry(identityId: String, id: Long) {
        val owner = database.identities().identity(identityId) ?: throw TaskException(TaskError.OWNER_CHANGED)
        val old = dao.find(id) ?: return
        if (old.ownerHost != owner.host || old.ownerUsername != owner.username) throw TaskException(TaskError.OWNER_CHANGED)
        if (old.action == TaskAction.DOWNLOAD && old.temporaryUri != null) {
            withContext(Dispatchers.IO) { exporter.cleanup(old) }
            old.workToken?.let { dao.cleaned(old.id, it) }
        }
        val folder = exporter.hasGrant(globals.settings.first().downloadDirectory)
        val batch = dao.all(identityId).firstOrNull { it.active }?.batchId ?: UUID.randomUUID().toString()
        if (dao.retry(identityId, id, batch, folder, System.currentTimeMillis()) != null) {
            if (old.action == TaskAction.DOWNLOAD && !folder) requestFolder(identityId)
            scheduler.enqueue()
        }
    }
    suspend fun reconcile(identityId: String, id: Long) = runner.reconcile(identityId, id)
    suspend fun dismiss(identityId: String, id: Long) { runner.awaitStopped(id); dao.dismiss(identityId, id) }
    suspend fun clearDone(identityId: String) { dao.all(identityId).filter { it.status == TaskStatus.CANCELED }.forEach { runner.awaitStopped(it.id) }; dao.clearDone(identityId) }
    suspend fun forgetDirectory() { val old = globals.settings.first().downloadDirectory; globals.downloadDirectory(null); exporter.forget(old) }
}
