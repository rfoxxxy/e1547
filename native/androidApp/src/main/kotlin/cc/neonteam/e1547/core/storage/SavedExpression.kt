package cc.neonteam.e1547.core.storage

import androidx.room3.*
import kotlinx.coroutines.flow.Flow

/** A query has one list behavior, matching the reference update/notify/bookmark modes. */
enum class SavedExpressionType { UPDATE, NOTIFY, BOOKMARK }

@Entity(tableName = "saved_expressions",
    foreignKeys = [ForeignKey(entity = IdentityRecord::class, parentColumns = ["id"], childColumns = ["identityId"], onDelete = ForeignKey.CASCADE)],
    indices = [Index(value = ["identityId", "expression"], unique = true)])
data class SavedExpressionRecord(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val identityId: String,
    val expression: String,
    val type: SavedExpressionType,
    val title: String? = null,
    val alias: String? = null,
    val latest: Long? = null,
    val unseen: Int = 0,
    val thumbnail: String? = null,
    val updatedAt: Long? = null,
)

/** Follow lookups by text ignore case, like the reference; an exact match wins over older case variants. */
fun List<SavedExpressionRecord>.byExpression(expression: String) =
    firstOrNull { it.expression == expression } ?: firstOrNull { it.expression.equals(expression, ignoreCase = true) }

@Dao
abstract class SavedExpressionDao {
    @Query("SELECT * FROM saved_expressions WHERE identityId = :identityId ORDER BY latest DESC, COALESCE(title, expression) DESC")
    abstract fun observe(identityId: String): Flow<List<SavedExpressionRecord>>
    open suspend fun find(identityId: String, expression: String): SavedExpressionRecord? = all(identityId).byExpression(expression)
    @Query("SELECT * FROM saved_expressions WHERE identityId = :identityId ORDER BY id")
    abstract suspend fun all(identityId: String): List<SavedExpressionRecord>
    @Query("SELECT * FROM saved_expressions WHERE id = :id AND identityId = :identityId")
    abstract suspend fun findId(identityId: String, id: Long): SavedExpressionRecord?
    @Upsert abstract suspend fun save(record: SavedExpressionRecord)
    @Upsert protected abstract suspend fun notification(record: FollowNotificationRecord)
    @Query("SELECT * FROM follow_notifications WHERE followId = :id")
    protected abstract suspend fun notification(id: Long): FollowNotificationRecord?
    @Query("UPDATE saved_expressions SET updatedAt = NULL WHERE identityId = :identityId AND type != 'BOOKMARK'")
    abstract suspend fun force(identityId: String)
    @Query("SELECT COUNT(*) FROM identities WHERE id = :identityId AND revision = :revision")
    protected abstract suspend fun currentIdentity(identityId: String, revision: Long): Int

    @Query("DELETE FROM notification_attempts WHERE followId = :id")
    protected abstract suspend fun clearAttempts(id: Long)
    @Query("SELECT blacklist FROM account_preferences WHERE identityId = :identityId")
    protected abstract suspend fun blacklist(identityId: String): String?
    @Query("SELECT id, host, username, revision FROM identities WHERE id = :identityId")
    protected abstract suspend fun owner(identityId: String): IdentitySummary?

    @Transaction
    open suspend fun commit(expected: SavedExpressionRecord, next: SavedExpressionRecord, revision: Long? = null, expectedBlacklist: String? = null): Boolean {
        if (revision != null && currentIdentity(expected.identityId, revision) == 0) return false
        if (expectedBlacklist != null && blacklist(expected.identityId) != expectedBlacklist) return false
        if (findId(expected.identityId, expected.id) != expected) return false
        save(next)
        if (next.unseen == 0 || next.type != SavedExpressionType.NOTIFY) clearAttempts(next.id)
        val delta = next.unseen - expected.unseen
        if (next.type == SavedExpressionType.NOTIFY && delta > 0 || expected.type == SavedExpressionType.NOTIFY &&
            (expected.unseen > 0 && next.unseen == 0 || next.type != SavedExpressionType.NOTIFY)) {
            val pendingDelta = notification(next.id)?.takeIf { it.pending && !it.attempted && it.unseen > 0 }?.delta ?: 0
            val owner = owner(next.identityId) ?: return false
            notification(FollowNotificationRecord(next.id, next.identityId, next.expression, next.title ?: next.expression.replace('_', ' '),
                next.latest, next.thumbnail, if (next.type == SavedExpressionType.NOTIFY) next.unseen else 0, if (next.unseen > 0) pendingDelta + delta.coerceAtLeast(0) else 0, java.util.UUID.randomUUID().toString(), ownerHost = owner.host, ownerUsername = owner.username))
        }
        return true
    }
    @Transaction
    open suspend fun removeTracked(identityId: String, expression: String) {
        val current = find(identityId, expression) ?: return
        if (current.type == SavedExpressionType.NOTIFY) {
            commit(current, current.copy(unseen = 0))
        }
        remove(identityId, current.expression)
    }
    @Transaction
    open suspend fun editLists(identityId: String, lists: Map<SavedExpressionType, List<String>>) {
        val desired = linkedMapOf<String, SavedExpressionType>()
        lists.forEach { (type, rows) -> rows.map(String::trim).filter(String::isNotEmpty).forEach { desired[it] = type } }
        val existing = all(identityId)
        existing.filter { it.expression !in desired }.forEach { removeTracked(identityId, it.expression) }
        desired.forEach { (expression, type) ->
            val previous = existing.firstOrNull { it.expression == expression }
            if (previous == null) save(SavedExpressionRecord(identityId = identityId, expression = expression, type = type))
            else if (previous.type != type) commit(previous, previous.copy(type = type))
        }
    }

    @Transaction
    open suspend fun changeTypes(identityId: String, ids: Set<Long>, type: SavedExpressionType) {
        ids.forEach { id ->
            val current = findId(identityId, id) ?: return@forEach
            if (current.type != type) commit(current, current.copy(type = type))
        }
    }
    @Query("DELETE FROM saved_expressions WHERE identityId = :identityId AND expression = :expression")
    abstract suspend fun remove(identityId: String, expression: String)

    @Transaction
    open suspend fun edit(identityId: String, id: Long?, expression: String, title: String?, type: SavedExpressionType) {
        val old = id?.let { findId(identityId, it) }
        if (expression.isBlank()) { old?.let { removeTracked(identityId, it.expression) }; return }
        val duplicate = find(identityId, expression)
        require(duplicate == null || duplicate.id == id)
        if (old?.expression == expression) commit(old, old.copy(title = title, type = type))
        else {
            old?.let { removeTracked(identityId, it.expression) }
            save(SavedExpressionRecord(identityId = identityId, expression = expression, type = type, title = title))
        }
    }

    @Transaction
    open suspend fun toggle(identityId: String, expression: String, type: SavedExpressionType) {
        require(expression.isNotBlank())
        val current = find(identityId, expression)
        when {
            type == SavedExpressionType.UPDATE && current?.type in setOf(SavedExpressionType.UPDATE, SavedExpressionType.NOTIFY) -> removeTracked(identityId, expression)
            type == SavedExpressionType.NOTIFY && current?.type == SavedExpressionType.NOTIFY -> commit(current, current.copy(type = SavedExpressionType.UPDATE))
            type == SavedExpressionType.BOOKMARK && current?.type == SavedExpressionType.BOOKMARK -> removeTracked(identityId, expression)
            else -> if (current == null) save(SavedExpressionRecord(identityId = identityId, expression = expression, type = type)) else commit(current, current.copy(type = type))
        }
    }
}
