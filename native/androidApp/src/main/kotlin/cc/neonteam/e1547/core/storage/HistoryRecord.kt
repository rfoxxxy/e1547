package cc.neonteam.e1547.core.storage

import androidx.room3.*
import kotlinx.coroutines.flow.Flow

@Entity(tableName = "history", foreignKeys = [ForeignKey(entity = IdentityRecord::class, parentColumns = ["id"],
    childColumns = ["identityId"], onDelete = ForeignKey.CASCADE)], indices = [Index(value = ["identityId", "visitedAt"])])
data class HistoryRecord(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val identityId: String,
    val visitedAt: Long,
    val link: String,
    val title: String?,
    val subtitle: String?,
    val category: String,
    val type: String,
    val thumbnails: String,
)

/** The list never retains a complete description. Stored text remains unchanged. */
data class HistorySummary(
    val id: Long,
    val visitedAt: Long,
    val link: String,
    val title: String?,
    val subtitlePreview: String?,
    val hasDescription: Boolean,
    val category: String,
    val type: String,
    val thumbnails: String,
)

data class HistoryDescription(val id: Long, val link: String, val title: String?, val subtitle: String?)

@Dao
abstract class HistoryDao {
    @Query("SELECT * FROM history WHERE identityId = :identityId ORDER BY visitedAt DESC,id DESC")
    abstract suspend fun all(identityId: String): List<HistoryRecord>
    @Query("SELECT * FROM history WHERE identityId = :identityId ORDER BY visitedAt DESC, id DESC")
    abstract fun observe(identityId: String): Flow<List<HistoryRecord>>
    @Query("SELECT * FROM history WHERE identityId = :identityId AND visitedAt > :since")
    abstract suspend fun recent(identityId: String, since: Long): List<HistoryRecord>
    @Query("""SELECT id, visitedAt, link, title, substr(subtitle, 1, 400) AS subtitlePreview,
        subtitle IS NOT NULL AS hasDescription, category, type, thumbnails FROM history
        WHERE identityId = :identityId AND category IN (:categories) AND type IN (:types)
        AND (:start IS NULL OR visitedAt >= :start) AND (:end IS NULL OR visitedAt < :end)
        AND (:beforeTime IS NULL OR visitedAt < :beforeTime OR (visitedAt = :beforeTime AND id < :beforeId))
        ORDER BY visitedAt DESC, id DESC LIMIT :limit""")
    abstract suspend fun page(identityId: String, categories: List<String>, types: List<String>, start: Long?, end: Long?,
        beforeTime: Long?, beforeId: Long?, limit: Int): List<HistorySummary>
    @Query("SELECT subtitle FROM history WHERE identityId = :identityId AND id = :id")
    abstract suspend fun subtitle(identityId: String, id: Long): String?
    @Query("SELECT id, link, title, subtitle FROM history WHERE identityId = :identityId AND id = :id")
    abstract suspend fun description(identityId: String, id: Long): HistoryDescription?
    @Query("""SELECT EXISTS(SELECT 1 FROM history WHERE identityId = :identityId AND visitedAt > :since
        AND link = :link AND title IS :title AND subtitle IS :subtitle AND category = :category
        AND type = :type AND thumbnails = :thumbnails)""")
    protected abstract suspend fun duplicate(identityId: String, since: Long, link: String, title: String?, subtitle: String?,
        category: String, type: String, thumbnails: String): Boolean
    @Insert abstract suspend fun insert(record: HistoryRecord)
    @Query("DELETE FROM history WHERE identityId = :identityId AND id IN (:ids)")
    abstract suspend fun delete(identityId: String, ids: List<Long>)
    @Query("DELETE FROM history WHERE identityId = :identityId")
    abstract suspend fun clear(identityId: String)
    @Query("DELETE FROM history WHERE identityId = :identityId AND (visitedAt <= :cutoff OR id NOT IN (SELECT id FROM history WHERE identityId = :identityId ORDER BY visitedAt DESC, id DESC LIMIT 5000))")
    abstract suspend fun trim(identityId: String, cutoff: Long)
    @Query("SELECT * FROM account_preferences WHERE identityId = :identityId")
    protected abstract suspend fun preferences(identityId: String): AccountPreferences?
    @Transaction
    open suspend fun record(value: HistoryRecord): Boolean {
        if (preferences(value.identityId)?.writeHistory != true) return false
        val duplicate = duplicate(value.identityId, value.visitedAt - 180_000, value.link, value.title,
            value.subtitle, value.category, value.type, value.thumbnails)
        if (!duplicate) insert(value)
        return !duplicate
    }
}
