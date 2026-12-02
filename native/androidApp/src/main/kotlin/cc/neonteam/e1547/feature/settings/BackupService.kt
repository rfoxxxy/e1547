package cc.neonteam.e1547.feature.settings

import android.content.Context
import android.net.Uri
import androidx.room3.withReadTransaction
import androidx.room3.withWriteTransaction
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.identity.IdentitySecrets
import cc.neonteam.e1547.core.identity.SecretVault
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.follows.FollowSync
import cc.neonteam.e1547.feature.tasks.*
import dagger.hilt.android.qualifiers.ApplicationContext
import java.util.UUID
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

data class BackupState(val busy: Boolean = false, val committed: Boolean = false, val error: BackupError? = null, val unavailable: Boolean = false) {
    val blocked: Boolean get() = busy || committed || unavailable
}

@Singleton
class BackupService @Inject constructor(@ApplicationContext private val context: Context, private val database: AppDatabase,
    private val preferences: GlobalPreferences, private val vault: SecretVault, private val sessions: ApiSessionProvider,
    private val follows: FollowSync, private val tasks: TaskRunner) {
    private val mutex = Mutex()
    val state = MutableStateFlow(BackupState())
    private val dao get() = database.restoreProjection()

    suspend fun snapshot(): NativeBackup {
        val settings = preferences.settings.first()
        return database.withReadTransaction {
            val identities = database.identities().summaries().map { owner ->
                val prefs = requireNotNull(database.identities().preferences(owner.id))
                BackupIdentity(owner.id, owner.host, owner.username,
                    BackupAccount(prefs.homeTags, prefs.blacklist, prefs.perPage, prefs.gridColumns, prefs.blacklistLocal, prefs.writeHistory, prefs.trimHistory, prefs.pageSizeLocal),
                    database.savedExpressions().all(owner.id).map { BackupFollow(it.id, it.expression, it.type.name, it.title, it.alias, it.latest, it.unseen, BackupCodec.publicMediaLink(it.thumbnail), it.updatedAt) },
                    database.history().all(owner.id).map { BackupHistory(it.id, it.visitedAt, it.link, it.title, it.subtitle, it.category, it.type,
                        Json.decodeFromString<List<String>>(it.thumbnails).mapNotNull(BackupCodec::publicMediaLink)) },
                    database.tasks().all(owner.id).map { BackupTask(it.id, it.ownerHost, it.ownerUsername, it.action.name, it.postId, it.status.name, it.error?.name, it.createdAt, it.completedAt,
                        it.batchId, it.fileName, it.upvoteAfterFavorite, it.remoteAttempted, it.remoteApplied, it.needsReconciliation) })
            }
            NativeBackup(createdAt = System.currentTimeMillis(), settings = BackupSettings.from(settings).copy(activeIdentity = settings.activeIdentity?.takeIf { id -> identities.any { it.id == id } }), identities = identities)
        }.also(BackupCodec::validate)
    }
    suspend fun export(uri: Uri) = withContext(Dispatchers.IO) {
        val text = BackupCodec.encode(snapshot())
        (context.contentResolver.openOutputStream(uri, "wt") ?: throw BackupException(BackupError.STORAGE)).bufferedWriter(Charsets.UTF_8).use { it.write(text) }
    }
    suspend fun preview(uri: Uri): BackupPreview = withContext(Dispatchers.IO) {
        val parsed = (context.contentResolver.openInputStream(uri) ?: throw BackupException(BackupError.STORAGE)).bufferedReader(Charsets.UTF_8).use { BackupCodec.decode(it.readText()) }
        BackupPreview(parsed, BackupCounts.from(snapshot()))
    }
    /** A durable Room projection is replayed before identities are initialized on every process start. */
    suspend fun recover(): Boolean = mutex.withLock { recoverLocked() }
    private suspend fun recoverLocked(): Boolean {
        val pending = try { dao.pending() } catch (error: Exception) {
            if (error is CancellationException) throw error
            state.value = BackupState(error = BackupError.STORAGE, unavailable = true)
            return false
        }
        if (pending == null) { state.value = BackupState(); return true }
        state.value = BackupState(busy = true, committed = true)
        return try {
            val settings = Json.decodeFromString<BackupSettings>(pending.settings)
            val effective = settings.applyTo(preferences.settings.first(), pending.activeIdentity)
            preferences.projectRestore(effective)
            preferences.finishRestore(effective) // DataStore's suspend update completes after durable disk persistence.
            dao.clear()
            state.value = BackupState()
            true
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            state.value = BackupState(committed = true, error = BackupError.FINALIZING)
            false
        }
    }
    suspend fun restore(backup: NativeBackup): Boolean = mutex.withLock {
        BackupCodec.validate(backup)
        if (dao.pending() != null && !recoverLocked()) return false
        state.value = BackupState(busy = true)
        var committed = false
        var finalized = false
        try {
            val currentSettings = preferences.settings.first()
            val ids = backup.identities.associate { it.id to UUID.randomUUID().toString() }
            val active = requireNotNull(ids[backup.settings.activeIdentity] ?: ids.values.firstOrNull())
            val effective = backup.settings.applyTo(currentSettings, active)
            // Encrypt empty credentials before the write transaction. Existing device lock/privacy state is untouched.
            val encrypted = withContext(Dispatchers.IO) { ids.values.associateWith { vault.seal(it, IdentitySecrets()) } }
            database.identities().summaries().forEach { follows.cancel(it.id) }
            sessions.invalidate()
            tasks.maintenance {
                currentCoroutineContext().ensureActive()
                withContext(NonCancellable) {
                    database.withWriteTransaction {
                        database.identities().summaries().forEach { database.identities().deleteIdentity(it.id) }
                        backup.identities.forEach { old ->
                            val id = requireNotNull(ids[old.id]); val prefs = old.preferences
                            database.identities().create(IdentityRecord(id, old.host, old.username, requireNotNull(encrypted[id])),
                                AccountPreferences(id, prefs.homeTags, prefs.blacklist, prefs.perPage, prefs.gridColumns, prefs.blacklistLocal, prefs.writeHistory, prefs.trimHistory, prefs.pageSizeLocal))
                            old.follows.forEach { row -> database.savedExpressions().save(SavedExpressionRecord(row.id, id, row.expression, SavedExpressionType.valueOf(row.type),
                                row.title, row.alias, row.latest, row.unseen, row.thumbnail, row.updatedAt)) }
                            old.history.forEach { row -> database.history().insert(HistoryRecord(row.id, id, row.visitedAt, row.link, row.title, row.subtitle, row.category, row.type, Json.encodeToString(row.thumbnails))) }
                            old.tasks.forEach { row ->
                                val action = TaskAction.valueOf(row.action)
                                val oldStatus = TaskStatus.valueOf(row.status)
                                val unfinished = oldStatus in setOf(TaskStatus.PENDING, TaskStatus.WAITING_FOLDER, TaskStatus.RUNNING, TaskStatus.PUBLISHING, TaskStatus.UNCERTAIN, TaskStatus.PAUSED)
                                database.tasks().insert(TaskRecord(id = row.id, identityId = id, ownerHost = row.ownerHost, ownerUsername = row.ownerUsername, action = action,
                                    postId = row.postId, status = if (unfinished) TaskStatus.PAUSED else oldStatus, error = row.error?.let(TaskError::valueOf), createdAt = row.createdAt,
                                    completedAt = row.completedAt, batchId = row.batchId, fileName = row.fileName, upvoteAfterFavorite = row.upvoteAfterFavorite,
                                    remoteAttempted = row.remoteAttempted, remoteApplied = row.remoteApplied,
                                    reconcileRequired = action != TaskAction.DOWNLOAD && (row.requiresReconciliation || row.remoteAttempted && row.remoteApplied == null)))
                            }
                        }
                        dao.save(RestoreProjection(settings = Json.encodeToString(backup.settings), activeIdentity = active))
                    }
                    committed = true
                    // Publish the new identity selection immediately. A later preferences failure cannot revive old credentials.
                    preferences.projectRestore(effective)
                    state.value = BackupState(busy = true, committed = true)
                    preferences.finishRestore(effective)
                    dao.clear()
                    finalized = true
                    state.value = BackupState()
                }
            }
            true
        } catch (error: Exception) {
            if (finalized) { state.value = BackupState(); return@withLock true }
            state.value = BackupState(committed = committed, error = if (committed) BackupError.FINALIZING else BackupError.STORAGE)
            if (error is CancellationException && !committed) throw error
            if (committed) false else throw BackupException(BackupError.STORAGE)
        }
    }
}
