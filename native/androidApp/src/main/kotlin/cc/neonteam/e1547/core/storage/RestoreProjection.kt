package cc.neonteam.e1547.core.storage

import androidx.room3.*

/** Committed alongside record replacement; removed only after DataStore.edit durably completes. */
@Entity(tableName = "restore_projection")
data class RestoreProjection(@PrimaryKey val id: Int = 1, val settings: String, val activeIdentity: String)
@Dao interface RestoreProjectionDao {
    @Query("SELECT * FROM restore_projection WHERE id = 1") suspend fun pending(): RestoreProjection?
    @Upsert suspend fun save(value: RestoreProjection)
    @Query("DELETE FROM restore_projection WHERE id = 1") suspend fun clear()
}
