package cc.neonteam.e1547.core.storage

import cc.neonteam.e1547.feature.tasks.FileArtifact
import cc.neonteam.e1547.feature.tasks.FileArtifactDao
import cc.neonteam.e1547.feature.tasks.TaskRecord
import cc.neonteam.e1547.feature.tasks.TaskDao
import android.content.Context
import androidx.room3.*
import androidx.room3.migration.Migration
import androidx.sqlite.SQLiteConnection
import androidx.sqlite.execSQL
import androidx.sqlite.driver.bundled.BundledSQLiteDriver
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow

@Entity(tableName = "identities", indices = [Index(value = ["host", "username"], unique = true)])
data class IdentityRecord(
    @PrimaryKey val id: String,
    val host: String,
    val username: String = "",
    val encryptedSecrets: ByteArray,
    val revision: Long = 0,
)

/** Deliberately excludes encrypted credentials and potentially large account text. */
data class IdentitySummary(val id: String, val host: String, val username: String, val revision: Long) {
    val isGuest: Boolean get() = username.isEmpty()
}

@Entity(
    tableName = "account_preferences",
    foreignKeys = [ForeignKey(entity = IdentityRecord::class, parentColumns = ["id"], childColumns = ["identityId"], onDelete = ForeignKey.CASCADE)],
)
data class AccountPreferences(
    @PrimaryKey val identityId: String,
    val homeTags: String = "",
    val blacklist: String = "",
    val perPage: Int = 80,
    val gridColumns: Int = 3,
    @ColumnInfo(defaultValue = "0") val blacklistLocal: Boolean = false,
    @ColumnInfo(defaultValue = "1") val writeHistory: Boolean = true,
    @ColumnInfo(defaultValue = "0") val trimHistory: Boolean = false,
    @ColumnInfo(defaultValue = "0") val pageSizeLocal: Boolean = false,
)

@Entity(
    tableName = "account_profiles",
    foreignKeys = [ForeignKey(entity = IdentityRecord::class, parentColumns = ["id"], childColumns = ["identityId"], onDelete = ForeignKey.CASCADE)],
)
data class AccountProfile(
    @PrimaryKey val identityId: String,
    val remoteId: Long,
    val name: String,
    val avatarId: Long?,
    val croppedAvatar: Boolean,
    val level: Int?,
    val levelName: String?,
)

@Dao
abstract class IdentityDao {
    @Query("SELECT id, host, username, revision FROM identities ORDER BY host, username")
    abstract fun observeIdentities(): Flow<List<IdentitySummary>>
    @Query("SELECT id, host, username, revision FROM identities ORDER BY host, username")
    abstract suspend fun summaries(): List<IdentitySummary>
    @Query("SELECT COUNT(*) FROM identities WHERE id = :id AND host = :host AND username = :username AND revision = :revision")
    abstract suspend fun matches(id: String, host: String, username: String, revision: Long): Int
    @Query("SELECT * FROM identities WHERE id = :id")
    abstract suspend fun identity(id: String): IdentityRecord?
    @Query("SELECT * FROM account_preferences WHERE identityId = :id")
    abstract suspend fun preferences(id: String): AccountPreferences?
    @Query("SELECT * FROM account_preferences WHERE identityId = :id")
    abstract fun observePreferences(id: String): Flow<AccountPreferences?>
    @Query("SELECT * FROM account_profiles WHERE identityId = :id")
    abstract fun observeProfile(id: String): Flow<AccountProfile?>
    @Insert abstract suspend fun insertIdentity(identity: IdentityRecord)
    @Insert abstract suspend fun insertPreferences(preferences: AccountPreferences)
    @Update abstract suspend fun updateIdentity(identity: IdentityRecord)
    @Update abstract suspend fun updatePreferences(preferences: AccountPreferences)
    @Upsert abstract suspend fun upsertProfile(profile: AccountProfile)
    @Query("DELETE FROM account_profiles WHERE identityId = :id")
    abstract suspend fun clearProfile(id: String)
    @Query("DELETE FROM identities WHERE id = :id")
    abstract suspend fun deleteIdentity(id: String)

    @Transaction
    open suspend fun create(identity: IdentityRecord, preferences: AccountPreferences, profile: AccountProfile? = null) {
        insertIdentity(identity)
        insertPreferences(preferences)
        profile?.let { upsertProfile(it) }
    }

    @Transaction
    open suspend fun saveEdited(identity: IdentityRecord, preferences: AccountPreferences, profile: AccountProfile?, clearOldProfile: Boolean) {
        updateIdentity(identity)
        updatePreferences(preferences)
        if (clearOldProfile) clearProfile(identity.id)
        profile?.let { upsertProfile(it) }
    }

    @Transaction
    open suspend fun saveProfile(profile: AccountProfile, blacklist: String?, perPage: Int?, expectedRevision: Long) {
        if (identity(profile.identityId)?.revision != expectedRevision) return
        upsertProfile(profile)
        val current = preferences(profile.identityId) ?: return
        updatePreferences(current.copy(blacklist = if (current.blacklistLocal) current.blacklist else blacklist ?: current.blacklist, perPage = if (current.pageSizeLocal) current.perPage else perPage ?: current.perPage))
    }
}

@Database(entities = [IdentityRecord::class, AccountPreferences::class, AccountProfile::class, SavedExpressionRecord::class, FollowNotificationRecord::class, HistoryRecord::class, NotificationAttempt::class, TaskRecord::class, RestoreProjection::class, FileArtifact::class], version = 9, exportSchema = true)
abstract class AppDatabase : RoomDatabase() {
    abstract fun identities(): IdentityDao
    abstract fun savedExpressions(): SavedExpressionDao
    abstract fun followNotifications(): FollowNotificationDao
    abstract fun history(): HistoryDao
    abstract fun tasks(): TaskDao
    abstract fun restoreProjection(): RestoreProjectionDao
    abstract fun fileArtifacts(): FileArtifactDao

    companion object {
        val MIGRATION_1_2 = object : Migration(1, 2) {
            override suspend fun migrate(connection: SQLiteConnection) {
                connection.execSQL("ALTER TABLE account_preferences ADD COLUMN blacklistLocal INTEGER NOT NULL DEFAULT 0")
                connection.execSQL("""CREATE TABLE IF NOT EXISTS saved_expressions (
                    id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, identityId TEXT NOT NULL,
                    expression TEXT NOT NULL, type TEXT NOT NULL, title TEXT, alias TEXT,
                    latest INTEGER, unseen INTEGER NOT NULL, thumbnail TEXT, updatedAt INTEGER,
                    FOREIGN KEY(identityId) REFERENCES identities(id) ON UPDATE NO ACTION ON DELETE CASCADE)""")
                connection.execSQL("CREATE UNIQUE INDEX IF NOT EXISTS index_saved_expressions_identityId_expression ON saved_expressions(identityId, expression)")
            }
        }
        val MIGRATION_2_3 = object : Migration(2, 3) {
            override suspend fun migrate(connection: SQLiteConnection) {
                connection.execSQL("ALTER TABLE account_preferences ADD COLUMN writeHistory INTEGER NOT NULL DEFAULT 1")
                connection.execSQL("ALTER TABLE account_preferences ADD COLUMN trimHistory INTEGER NOT NULL DEFAULT 0")
                connection.execSQL("""CREATE TABLE IF NOT EXISTS follow_notifications (
                    followId INTEGER NOT NULL PRIMARY KEY, identityId TEXT NOT NULL, expression TEXT NOT NULL,
                    title TEXT NOT NULL, latest INTEGER, thumbnail TEXT, unseen INTEGER NOT NULL, delta INTEGER NOT NULL,
                    token TEXT NOT NULL, pending INTEGER NOT NULL,
                    FOREIGN KEY(identityId) REFERENCES identities(id) ON UPDATE NO ACTION ON DELETE CASCADE)""")
                connection.execSQL("CREATE INDEX IF NOT EXISTS index_follow_notifications_identityId ON follow_notifications(identityId)")
                connection.execSQL("""CREATE TABLE IF NOT EXISTS history (
                    id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, identityId TEXT NOT NULL, visitedAt INTEGER NOT NULL,
                    link TEXT NOT NULL, title TEXT, subtitle TEXT, category TEXT NOT NULL, type TEXT NOT NULL, thumbnails TEXT NOT NULL,
                    FOREIGN KEY(identityId) REFERENCES identities(id) ON UPDATE NO ACTION ON DELETE CASCADE)""")
                connection.execSQL("CREATE INDEX IF NOT EXISTS index_history_identityId_visitedAt ON history(identityId, visitedAt)")
            }
        }
        val MIGRATION_3_4 = object : Migration(3, 4) {
            override suspend fun migrate(connection: SQLiteConnection) {
                connection.execSQL("ALTER TABLE follow_notifications ADD COLUMN attempted INTEGER NOT NULL DEFAULT 0")
                connection.execSQL("ALTER TABLE follow_notifications ADD COLUMN ownerHost TEXT NOT NULL DEFAULT ''")
                connection.execSQL("ALTER TABLE follow_notifications ADD COLUMN ownerUsername TEXT NOT NULL DEFAULT ''")
                // Older events had no owner proof. Keep counters, never replay them under a possibly edited account.
                connection.execSQL("UPDATE follow_notifications SET pending = 0")
            }
        }
        val MIGRATION_4_5 = object : Migration(4, 5) {
            override suspend fun migrate(connection: SQLiteConnection) {
                connection.execSQL("""CREATE TABLE IF NOT EXISTS notification_attempts (
                    token TEXT NOT NULL PRIMARY KEY, followId INTEGER NOT NULL, identityId TEXT NOT NULL,
                    expression TEXT NOT NULL, title TEXT NOT NULL, latest INTEGER, thumbnail TEXT,
                    unseen INTEGER NOT NULL, delta INTEGER NOT NULL, ownerHost TEXT NOT NULL, ownerUsername TEXT NOT NULL,
                    FOREIGN KEY(identityId) REFERENCES identities(id) ON UPDATE NO ACTION ON DELETE CASCADE)""")
                connection.execSQL("CREATE INDEX IF NOT EXISTS index_notification_attempts_identityId ON notification_attempts(identityId)")
                connection.execSQL("CREATE INDEX IF NOT EXISTS index_notification_attempts_followId ON notification_attempts(followId)")
                connection.execSQL("""INSERT INTO notification_attempts (token,followId,identityId,expression,title,latest,thumbnail,unseen,delta,ownerHost,ownerUsername)
                    SELECT token,followId,identityId,expression,title,latest,thumbnail,unseen,delta,ownerHost,ownerUsername
                    FROM follow_notifications WHERE pending = 1 AND attempted = 1""")
            }
        }
        val MIGRATION_5_6 = object : Migration(5, 6) {
            override suspend fun migrate(connection: SQLiteConnection) {
                connection.execSQL("""CREATE TABLE IF NOT EXISTS tasks (
                    id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, identityId TEXT NOT NULL, ownerHost TEXT NOT NULL, ownerUsername TEXT NOT NULL,
                    action TEXT NOT NULL, postId INTEGER NOT NULL, status TEXT NOT NULL, error TEXT, createdAt INTEGER NOT NULL, completedAt INTEGER,
                    batchId TEXT NOT NULL, previewUrl TEXT, fileUrl TEXT, fileName TEXT, bytesDone INTEGER NOT NULL, bytesTotal INTEGER NOT NULL,
                    upvoteAfterFavorite INTEGER NOT NULL, remoteAttempted INTEGER NOT NULL, remoteApplied INTEGER, workToken TEXT,
                    directoryUri TEXT, temporaryUri TEXT, outputUri TEXT, sha256 TEXT,
                    FOREIGN KEY(identityId) REFERENCES identities(id) ON UPDATE NO ACTION ON DELETE CASCADE)""")
                connection.execSQL("CREATE INDEX IF NOT EXISTS index_tasks_identityId ON tasks(identityId)")
                connection.execSQL("CREATE INDEX IF NOT EXISTS index_tasks_status_createdAt_id ON tasks(status,createdAt,id)")
            }
        }
        val MIGRATION_6_7 = object : Migration(6, 7) {
            override suspend fun migrate(connection: SQLiteConnection) {
                connection.execSQL("ALTER TABLE tasks ADD COLUMN reconcileRequired INTEGER NOT NULL DEFAULT 0")
                connection.execSQL("CREATE TABLE IF NOT EXISTS restore_projection (id INTEGER NOT NULL PRIMARY KEY, settings TEXT NOT NULL, activeIdentity TEXT NOT NULL)")
            }
        }
        val MIGRATION_7_8 = object : Migration(7, 8) {
            override suspend fun migrate(connection: SQLiteConnection) {
                connection.execSQL("ALTER TABLE account_preferences ADD COLUMN pageSizeLocal INTEGER NOT NULL DEFAULT 0")
            }
        }
        val MIGRATION_8_9 = object : Migration(8, 9) {
            override suspend fun migrate(connection: SQLiteConnection) {
                connection.execSQL("CREATE TABLE IF NOT EXISTS file_artifacts (token TEXT NOT NULL PRIMARY KEY, taskId INTEGER NOT NULL, directoryUri TEXT NOT NULL, fileName TEXT NOT NULL, sha256 TEXT NOT NULL, phase TEXT NOT NULL)")
                connection.execSQL("""INSERT OR IGNORE INTO file_artifacts (token,taskId,directoryUri,fileName,sha256,phase)
                    SELECT workToken,id,directoryUri,fileName,sha256,
                        CASE WHEN status = 'COMPLETED' THEN 'COMPLETED' WHEN status IN ('PUBLISHING','UNCERTAIN') THEN 'PUBLISHING' ELSE 'STAGED' END
                    FROM tasks WHERE action = 'DOWNLOAD' AND workToken IS NOT NULL AND directoryUri IS NOT NULL AND fileName IS NOT NULL AND sha256 IS NOT NULL""")
            }
        }
        const val DEFAULT_NAME = "e1547.db"
        fun open(context: Context, name: String = DEFAULT_NAME): AppDatabase =
            Room.databaseBuilder<AppDatabase>(context.applicationContext, name)
                .addMigrations(MIGRATION_1_2, MIGRATION_2_3, MIGRATION_3_4, MIGRATION_4_5, MIGRATION_5_6, MIGRATION_6_7, MIGRATION_7_8, MIGRATION_8_9)
                .setDriver(BundledSQLiteDriver())
                .setQueryCoroutineContext(Dispatchers.IO)
                .build()
    }
}
