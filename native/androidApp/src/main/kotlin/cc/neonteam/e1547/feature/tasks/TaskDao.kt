package cc.neonteam.e1547.feature.tasks

import androidx.room3.*
import kotlinx.coroutines.flow.Flow
import java.util.UUID

@Dao
abstract class TaskDao {
    @Query("SELECT COUNT(*) FROM tasks WHERE status IN ('PENDING','RUNNING','PUBLISHING')")
    abstract suspend fun workCount(): Int
    @Query("SELECT * FROM tasks WHERE identityId = :identityId ORDER BY createdAt DESC, id DESC")
    abstract fun observe(identityId: String): Flow<List<TaskRecord>>
    @Query("SELECT * FROM tasks WHERE status IN ('PENDING','RUNNING','PUBLISHING','WAITING_FOLDER') ORDER BY createdAt,id")
    abstract fun observeActive(): Flow<List<TaskRecord>>
    @Query("SELECT * FROM tasks WHERE identityId = :identityId ORDER BY createdAt DESC,id DESC")
    abstract suspend fun all(identityId: String): List<TaskRecord>
    @Query("SELECT * FROM tasks WHERE id = :id") abstract suspend fun find(id: Long): TaskRecord?
    @Insert abstract suspend fun insert(record: TaskRecord): Long
    @Query("DELETE FROM tasks WHERE id = :id") protected abstract suspend fun delete(id: Long)
    @Query("SELECT * FROM tasks WHERE status = 'PENDING' AND ((:downloads = 1 AND action = 'DOWNLOAD') OR (:downloads = 0 AND action != 'DOWNLOAD')) ORDER BY createdAt,id LIMIT 1")
    protected abstract suspend fun next(downloads: Boolean): TaskRecord?
    @Query("UPDATE tasks SET status = 'RUNNING', workToken = :token, error = NULL, bytesDone = 0 WHERE id = :id AND status = 'PENDING'")
    protected abstract suspend fun claim(id: Long, token: String): Int
    @Transaction
    open suspend fun claimNext(downloads: Boolean): TaskRecord? {
        val next = next(downloads) ?: return null
        val token = UUID.randomUUID().toString()
        return if (claim(next.id, token) == 1) next.copy(status = TaskStatus.RUNNING, workToken = token, error = null, bytesDone = 0) else null
    }
    @Query("SELECT * FROM tasks WHERE identityId IN (:identityIds) AND status IN ('PENDING','WAITING_FOLDER','RUNNING','PUBLISHING') ORDER BY id")
    protected abstract suspend fun queued(identityIds: List<String>): List<TaskRecord>
    private suspend fun insertFresh(records: List<TaskRecord>): List<Long> =
        if (records.isEmpty()) emptyList() else freshTasks(queued(records.map { it.identityId }.distinct()), records).map { insert(it) }
    /** Skips a request whose lane already queues the same action; see [freshTasks]. */
    @Transaction
    open suspend fun enqueue(records: List<TaskRecord>): List<Long> = insertFresh(records)
    @Query("UPDATE tasks SET fileUrl = :file, previewUrl = :preview, fileName = :name WHERE id = :id AND workToken = :token AND status = 'RUNNING'")
    abstract suspend fun media(id: Long, token: String, file: String?, preview: String?, name: String?): Int
    @Query("UPDATE tasks SET bytesDone = :done, bytesTotal = :total WHERE id = :id AND workToken = :token AND status = 'RUNNING'")
    abstract suspend fun progress(id: Long, token: String, done: Long, total: Long)
    @Query("UPDATE tasks SET remoteAttempted = 1 WHERE id = :id AND workToken = :token AND status = 'RUNNING'")
    abstract suspend fun attempted(id: Long, token: String): Int
    @Query("UPDATE tasks SET remoteApplied = 1 WHERE id = :id AND workToken = :token AND status IN ('RUNNING','CANCELED')")
    abstract suspend fun accepted(id: Long, token: String): Int
    @Query("SELECT revision FROM identities WHERE id = :identityId")
    protected abstract suspend fun ownerRevision(identityId: String): Long?
    @Query("SELECT * FROM tasks WHERE action = 'DOWNLOAD' AND temporaryUri IS NOT NULL AND status IN ('CANCELED','FAILED','PENDING')")
    abstract suspend fun cleanupCandidates(): List<TaskRecord>
    @Query("UPDATE tasks SET status = CASE WHEN status = 'CANCELED' THEN 'CANCELED' ELSE 'FAILED' END, error = 'PERMISSION' WHERE id = :id AND workToken = :token AND status IN ('RUNNING','PENDING','FAILED','CANCELED')")
    abstract suspend fun cleanupBlocked(id: Long, token: String)
    @Query("UPDATE tasks SET temporaryUri = NULL, directoryUri = NULL, sha256 = NULL WHERE id = :id AND workToken = :token AND status NOT IN ('RUNNING','PUBLISHING','UNCERTAIN')")
    abstract suspend fun cleaned(id: Long, token: String)
    @Query("SELECT * FROM tasks WHERE status IN ('RUNNING','PUBLISHING')")
    abstract suspend fun interrupted(): List<TaskRecord>
    @Transaction
    open suspend fun publish(id: Long, token: String, expectedRevision: Long, now: Long, publish: (TaskRecord) -> String): Boolean {
        val row = find(id)?.takeIf { it.workToken == token && it.status == TaskStatus.PUBLISHING } ?: return false
        if (ownerRevision(row.identityId) != expectedRevision) return false
        val output = publish(row)
        return complete(id, token, now, output = output) == 1
    }
    @Query("UPDATE tasks SET directoryUri = :directory, temporaryUri = :temporary, sha256 = :sha256 WHERE id = :id AND workToken = :token AND status = 'RUNNING'")
    abstract suspend fun staged(id: Long, token: String, directory: String, temporary: String?, sha256: String): Int
    @Upsert protected abstract suspend fun saveArtifact(value: FileArtifact)
    @Query("UPDATE file_artifacts SET phase = :phase WHERE token = :token")
    protected abstract suspend fun artifactPhase(token: String, phase: FileArtifactPhase)
    @Transaction
    open suspend fun prepareStage(id: Long, token: String, directory: String, sha256: String): Boolean {
        val row = find(id)?.takeIf { it.workToken == token && it.status == TaskStatus.RUNNING } ?: return false
        val name = row.fileName ?: return false
        if (staged(id, token, directory, null, sha256) != 1) return false
        saveArtifact(FileArtifact(token, id, directory, name, sha256))
        return true
    }
    @Query("UPDATE tasks SET status = 'PUBLISHING' WHERE id = :id AND workToken = :token AND status = 'RUNNING'")
    protected abstract suspend fun markPublishing(id: Long, token: String): Int
    @Transaction
    open suspend fun publishing(id: Long, token: String): Int {
        val changed = markPublishing(id, token)
        if (changed == 1) artifactPhase(token, FileArtifactPhase.PUBLISHING)
        return changed
    }
    @Query("UPDATE tasks SET status = 'COMPLETED', error = NULL, completedAt = :now, bytesDone = bytesTotal, outputUri = :output, temporaryUri = NULL, remoteApplied = :applied WHERE id = :id AND workToken = :token AND status IN ('RUNNING','PUBLISHING')")
    protected abstract suspend fun markComplete(id: Long, token: String, now: Long, output: String?, applied: Boolean?): Int
    @Transaction
    open suspend fun complete(id: Long, token: String, now: Long, output: String? = null, applied: Boolean? = null): Int {
        val changed = markComplete(id, token, now, output, applied)
        if (changed == 1) artifactPhase(token, FileArtifactPhase.COMPLETED)
        return changed
    }
    @Query("UPDATE tasks SET status = :status, error = :error, completedAt = :now, remoteApplied = :applied WHERE id = :id AND workToken = :token AND status IN ('RUNNING','PUBLISHING')")
    abstract suspend fun fail(id: Long, token: String, status: TaskStatus, error: TaskError, now: Long, applied: Boolean? = null): Int
    @Query("UPDATE tasks SET status = 'CANCELED', completedAt = :now, error = NULL WHERE id = :id AND identityId = :identityId AND status IN ('PENDING','RUNNING','WAITING_FOLDER','PAUSED')")
    abstract suspend fun cancel(identityId: String, id: Long, now: Long): Int
    @Query("UPDATE tasks SET status = 'CANCELED', completedAt = :now, error = NULL WHERE identityId = :identityId AND status IN ('PENDING','RUNNING','WAITING_FOLDER','PAUSED')")
    abstract suspend fun cancelAll(identityId: String, now: Long)
    @Query("UPDATE tasks SET status = 'PENDING', error = NULL WHERE identityId = :identityId AND id IN (:ids) AND status = 'WAITING_FOLDER'")
    abstract suspend fun folderReady(identityId: String, ids: List<Long>)
    @Query("UPDATE tasks SET status = 'FAILED', error = 'FOLDER_REQUIRED', completedAt = :now WHERE identityId = :identityId AND id IN (:ids) AND status = 'WAITING_FOLDER'")
    abstract suspend fun folderCanceled(identityId: String, ids: List<Long>, now: Long)
    @Query("UPDATE tasks SET status = :status, remoteApplied = :applied, reconcileRequired = 0, error = :error, completedAt = :now WHERE id = :id AND identityId = :identityId AND status IN ('CANCELED','UNCERTAIN','PAUSED')")
    abstract suspend fun reconciled(identityId: String, id: Long, status: TaskStatus, applied: Boolean?, error: TaskError?, now: Long): Int
    @Query("UPDATE tasks SET outputUri = :uri WHERE id = :id")
    abstract suspend fun recoveredOutput(id: Long, uri: String)
    @Transaction
    open suspend fun retry(identityId: String, id: Long, batch: String, folderAvailable: Boolean, now: Long): Long? {
        val old = find(id)?.takeIf { it.identityId == identityId && it.status in setOf(TaskStatus.FAILED, TaskStatus.CANCELED, TaskStatus.PAUSED) && !it.needsReconciliation } ?: return null
        // Like the reference, a retry whose lane already queues the same action only drops the old row.
        val new = insertFresh(listOf(old.copy(id = 0, batchId = batch, status = if (old.action == TaskAction.DOWNLOAD && !folderAvailable) TaskStatus.WAITING_FOLDER else TaskStatus.PENDING,
            error = null, createdAt = now, completedAt = null, bytesDone = 0, remoteAttempted = false, remoteApplied = null, workToken = null,
            directoryUri = null, temporaryUri = null, outputUri = null, sha256 = null, reconcileRequired = false))).firstOrNull()
        delete(old.id)
        return new
    }
    @Transaction
    open suspend fun dismiss(identityId: String, id: Long) {
        val row = find(id) ?: return
        if (row.identityId == identityId && !row.active) delete(id)
    }
    @Query("DELETE FROM tasks WHERE identityId = :identityId AND status IN ('COMPLETED','CANCELED')")
    abstract suspend fun clearDone(identityId: String)
    @Query("UPDATE tasks SET status = CASE WHEN action != 'DOWNLOAD' AND remoteApplied = 1 THEN 'COMPLETED' WHEN action != 'DOWNLOAD' AND remoteAttempted = 1 THEN 'UNCERTAIN' ELSE 'PENDING' END, error = CASE WHEN action != 'DOWNLOAD' AND remoteAttempted = 1 AND remoteApplied IS NULL THEN 'UNKNOWN_RESULT' ELSE NULL END, completedAt = CASE WHEN action != 'DOWNLOAD' AND remoteApplied = 1 THEN :now ELSE completedAt END WHERE status = 'RUNNING'")
    protected abstract suspend fun recoverRunning(now: Long)
    @Query("UPDATE tasks SET status = 'UNCERTAIN', error = 'UNKNOWN_RESULT' WHERE status = 'PUBLISHING'")
    protected abstract suspend fun recoverPublishing()
    @Transaction open suspend fun recover() { recoverRunning(System.currentTimeMillis()); recoverPublishing() }
    @Query("DELETE FROM tasks WHERE identityId = :identityId AND temporaryUri IS NULL AND completedAt IS NOT NULL AND ((status = 'COMPLETED' AND action = 'DOWNLOAD' AND completedAt < :downloadCutoff) OR (status IN ('FAILED','CANCELED') AND completedAt < :otherCutoff) OR (status = 'COMPLETED' AND action != 'DOWNLOAD' AND completedAt < :otherCutoff))")
    abstract suspend fun sweep(identityId: String, downloadCutoff: Long, otherCutoff: Long)
}
