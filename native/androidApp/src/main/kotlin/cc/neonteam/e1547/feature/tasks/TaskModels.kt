package cc.neonteam.e1547.feature.tasks

import androidx.room3.*
import cc.neonteam.e1547.core.storage.IdentityRecord
import e1547.api.ApiFailure
import e1547.api.ApiErrorKind

enum class TaskAction { DOWNLOAD, FAVORITE, UNFAVORITE }
enum class TaskStatus { PENDING, WAITING_FOLDER, RUNNING, PUBLISHING, COMPLETED, FAILED, CANCELED, UNCERTAIN, PAUSED }
enum class TaskError { NETWORK, AUTHENTICATION, CHALLENGE, FORBIDDEN, NOT_FOUND, RATE_LIMITED, SERVER, INVALID_RESPONSE,
    INVALID_FILE, FOLDER_REQUIRED, PERMISSION, STORAGE, OWNER_CHANGED, INTERRUPTED, UNKNOWN_RESULT, UNSUPPORTED_PROVIDER }

@Entity(tableName = "tasks", foreignKeys = [ForeignKey(entity = IdentityRecord::class, parentColumns = ["id"],
    childColumns = ["identityId"], onDelete = ForeignKey.CASCADE)], indices = [Index("identityId"), Index(value = ["status", "createdAt", "id"])])
data class TaskRecord(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val identityId: String,
    val ownerHost: String,
    val ownerUsername: String,
    val action: TaskAction,
    val postId: Long,
    val status: TaskStatus = TaskStatus.PENDING,
    val error: TaskError? = null,
    val createdAt: Long,
    val completedAt: Long? = null,
    val batchId: String,
    val previewUrl: String? = null,
    val fileUrl: String? = null,
    val fileName: String? = null,
    val bytesDone: Long = 0,
    val bytesTotal: Long = 0,
    val upvoteAfterFavorite: Boolean = false,
    val remoteAttempted: Boolean = false,
    val remoteApplied: Boolean? = null,
    val workToken: String? = null,
    val directoryUri: String? = null,
    val temporaryUri: String? = null,
    val outputUri: String? = null,
    val sha256: String? = null,
    @ColumnInfo(defaultValue = "0") val reconcileRequired: Boolean = false,
) {
    val active: Boolean get() = status in setOf(TaskStatus.PENDING, TaskStatus.WAITING_FOLDER, TaskStatus.RUNNING, TaskStatus.PUBLISHING)
    val needsReconciliation: Boolean get() = reconcileRequired || status == TaskStatus.UNCERTAIN || status in setOf(TaskStatus.CANCELED, TaskStatus.PAUSED) && remoteAttempted && remoteApplied == null
}

/** Reference lanes: a post's download is its own lane; favorite and unfavorite share one lane per post and owner. */
data class TaskLane(val identityId: String, val postId: Long, val download: Boolean)
val TaskRecord.lane get() = TaskLane(identityId, postId, action == TaskAction.DOWNLOAD)
/** Drops each request whose lane already has the same action queued or running, walking the batch in order. */
fun freshTasks(queued: List<TaskRecord>, requests: List<TaskRecord>): List<TaskRecord> {
    val lanes = queued.filter { it.active }.sortedBy { it.id }.associateTo(HashMap()) { it.lane to it.action }
    return requests.filter { lanes.put(it.lane, it.action) != it.action }
}

fun ApiFailure.taskError() = when (kind) {
    ApiErrorKind.AUTHENTICATION -> TaskError.AUTHENTICATION
    ApiErrorKind.CHALLENGE -> TaskError.CHALLENGE
    ApiErrorKind.FORBIDDEN -> TaskError.FORBIDDEN
    ApiErrorKind.NOT_FOUND -> TaskError.NOT_FOUND
    ApiErrorKind.RATE_LIMITED -> TaskError.RATE_LIMITED
    ApiErrorKind.INVALID_RESPONSE -> TaskError.INVALID_RESPONSE
    ApiErrorKind.VALIDATION -> TaskError.INVALID_FILE
    ApiErrorKind.TRANSPORT, ApiErrorKind.CANCELLED, ApiErrorKind.CLOSED -> TaskError.NETWORK
    ApiErrorKind.HTTP -> TaskError.SERVER
}
class TaskException(val reason: TaskError) : Exception(reason.name)
