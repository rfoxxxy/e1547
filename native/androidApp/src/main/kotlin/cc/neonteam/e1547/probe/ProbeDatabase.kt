package cc.neonteam.e1547.probe

import android.content.Context
import androidx.room3.Dao
import androidx.room3.Database
import androidx.room3.Entity
import androidx.room3.Insert
import androidx.room3.PrimaryKey
import androidx.room3.Query
import androidx.room3.Room
import androidx.room3.RoomDatabase
import androidx.sqlite.driver.bundled.BundledSQLiteDriver
import kotlinx.coroutines.Dispatchers

// P0 storage probe only. Product schemas and migrations start in P1.
@Entity(tableName = "probe_text")
data class ProbeText(
    @PrimaryKey val id: Long,
    val body: String,
    val notes: String,
)

@Dao
interface ProbeTextDao {
    @Insert
    suspend fun insert(records: List<ProbeText>)

    @Query("SELECT * FROM probe_text WHERE id = :id")
    suspend fun get(id: Long): ProbeText?

    @Query("SELECT id FROM probe_text ORDER BY id LIMIT :limit OFFSET :offset")
    suspend fun ids(limit: Int, offset: Int): List<Long>

    @Query("SELECT COUNT(*) FROM probe_text")
    suspend fun count(): Int
}

@Database(entities = [ProbeText::class], version = 1, exportSchema = true)
abstract class ProbeDatabase : RoomDatabase() {
    abstract fun text(): ProbeTextDao

    companion object {
        fun open(context: Context, name: String): ProbeDatabase =
            Room.databaseBuilder<ProbeDatabase>(context.applicationContext, name)
                .setDriver(BundledSQLiteDriver())
                .setQueryCoroutineContext(Dispatchers.IO)
                .build()
    }
}
