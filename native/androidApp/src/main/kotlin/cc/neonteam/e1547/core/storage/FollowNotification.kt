package cc.neonteam.e1547.core.storage

import androidx.room3.*
import kotlinx.coroutines.flow.Flow

/** Desired OS state and durable delivery checkpoint, committed together with the follow watermark. */
@Entity(tableName = "follow_notifications", foreignKeys = [ForeignKey(entity = IdentityRecord::class,
    parentColumns = ["id"], childColumns = ["identityId"], onDelete = ForeignKey.CASCADE)], indices = [Index("identityId")])
data class FollowNotificationRecord(
    @PrimaryKey val followId: Long,
    val identityId: String,
    val expression: String,
    val title: String,
    val latest: Long?,
    val thumbnail: String?,
    val unseen: Int,
    val delta: Int,
    val token: String,
    val pending: Boolean = true,
    @ColumnInfo(defaultValue = "0") val attempted: Boolean = false,
    @ColumnInfo(defaultValue = "''") val ownerHost: String = "",
    @ColumnInfo(defaultValue = "''") val ownerUsername: String = "",
)

/** An attempted event is immutable until receipt/ack, even if a newer delta replaces desired state. */
@Entity(tableName = "notification_attempts", foreignKeys = [ForeignKey(entity = IdentityRecord::class,
    parentColumns = ["id"], childColumns = ["identityId"], onDelete = ForeignKey.CASCADE)], indices = [Index("identityId"), Index("followId")])
data class NotificationAttempt(
    @PrimaryKey val token: String,
    val followId: Long,
    val identityId: String,
    val expression: String,
    val title: String,
    val latest: Long?,
    val thumbnail: String?,
    val unseen: Int,
    val delta: Int,
    val ownerHost: String,
    val ownerUsername: String,
) {
    constructor(event: FollowNotificationRecord) : this(event.token, event.followId, event.identityId, event.expression, event.title,
        event.latest, event.thumbnail, event.unseen, event.delta, event.ownerHost, event.ownerUsername)
    fun event() = FollowNotificationRecord(followId, identityId, expression, title, latest, thumbnail, unseen, delta, token,
        pending = true, attempted = true, ownerHost = ownerHost, ownerUsername = ownerUsername)
}

@Dao
abstract class FollowNotificationDao {
    @Query("SELECT * FROM follow_notifications WHERE pending = 1 ORDER BY followId")
    protected abstract suspend fun changes(): List<FollowNotificationRecord>
    @Query("SELECT * FROM notification_attempts ORDER BY followId, token")
    protected abstract suspend fun attempts(): List<NotificationAttempt>
    @Query("SELECT * FROM notification_attempts WHERE token = :token")
    protected abstract suspend fun attempted(token: String): NotificationAttempt?
    @Query("SELECT * FROM follow_notifications WHERE followId = :id AND token = :token AND pending = 1")
    protected abstract suspend fun current(id: Long, token: String): FollowNotificationRecord?
    @Insert(onConflict = OnConflictStrategy.IGNORE)
    protected abstract suspend fun insertAttempt(value: NotificationAttempt)
    @Query("DELETE FROM notification_attempts WHERE token = :token")
    protected abstract suspend fun removeAttempt(token: String)
    @Query("DELETE FROM notification_attempts WHERE followId = :id")
    protected abstract suspend fun removeAttempts(id: Long)
    @Transaction
    open suspend fun pending(): List<FollowNotificationRecord> {
        val updates = changes()
        return (updates.filter { it.unseen <= 0 } + attempts().map { it.event() } + updates.filter { it.unseen > 0 }).distinctBy { it.token }
    }
    @Query("SELECT * FROM follow_notifications WHERE identityId = :identityId AND unseen > 0")
    abstract suspend fun active(identityId: String): List<FollowNotificationRecord>
    @Query("SELECT * FROM follow_notifications ORDER BY followId")
    abstract fun observe(): Flow<List<FollowNotificationRecord>>
    @Query("UPDATE follow_notifications SET attempted = 1 WHERE followId = :id AND token = :token AND pending = 1")
    protected abstract suspend fun markAttempted(id: Long, token: String)
    @Transaction
    open suspend fun attempt(id: Long, token: String): Int {
        if (attempted(token) != null) return 1
        val event = current(id, token) ?: return 0
        insertAttempt(NotificationAttempt(event))
        markAttempted(id, token)
        return 1
    }
    @Query("UPDATE follow_notifications SET pending = 0 WHERE followId = :id AND token = :token")
    protected abstract suspend fun markAcknowledged(id: Long, token: String)
    @Transaction
    open suspend fun acknowledge(id: Long, token: String) { markAcknowledged(id, token); removeAttempt(token) }
    @Query("DELETE FROM follow_notifications WHERE followId = :id AND token = :token AND unseen = 0")
    protected abstract suspend fun removeCancellation(id: Long, token: String)
    @Transaction
    open suspend fun discardCancellation(id: Long, token: String) { removeCancellation(id, token); removeAttempts(id) }
}
