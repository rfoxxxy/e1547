package cc.neonteam.e1547.feature.tasks

import androidx.room3.*

/** Filesystem cleanup outlives task/account records. It carries no credentials or account identity. */
enum class FileArtifactPhase { STAGED, PUBLISHING, COMPLETED }
@Entity(tableName = "file_artifacts")
data class FileArtifact(@PrimaryKey val token: String, val taskId: Long, val directoryUri: String,
    val fileName: String, val sha256: String, val phase: FileArtifactPhase = FileArtifactPhase.STAGED)
@Dao interface FileArtifactDao {
    @Query("SELECT * FROM file_artifacts ORDER BY taskId") suspend fun all(): List<FileArtifact>
    @Query("SELECT * FROM file_artifacts WHERE token = :token") suspend fun find(token: String): FileArtifact?
    @Query("DELETE FROM file_artifacts WHERE token = :token") suspend fun remove(token: String)
}
