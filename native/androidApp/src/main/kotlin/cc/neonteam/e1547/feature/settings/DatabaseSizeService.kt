package cc.neonteam.e1547.feature.settings

import android.content.Context
import cc.neonteam.e1547.core.storage.AppDatabase
import dagger.hilt.android.qualifiers.ApplicationContext
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.NoSuchFileException
import java.nio.file.attribute.BasicFileAttributes
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

sealed interface DatabaseSizeState {
    data object Loading : DatabaseSizeState
    data class Available(val bytes: Long) : DatabaseSizeState
    data object Unavailable : DatabaseSizeState
    data object Failed : DatabaseSizeState
}

/** Physical bytes of the configured native database and its optional SQLite sidecars only. */
@Singleton
class DatabaseSizeService internal constructor(
    private val databaseFile: File,
    private val fileBytes: (File) -> Long? = ::databaseFileBytes,
) {
    @Inject constructor(@ApplicationContext context: Context) : this(context.getDatabasePath(AppDatabase.DEFAULT_NAME))

    private val lock = Mutex()
    private val mutableState = MutableStateFlow<DatabaseSizeState>(DatabaseSizeState.Loading)
    val state = mutableState.asStateFlow()

    suspend fun measure() = lock.withLock {
        mutableState.value = DatabaseSizeState.Loading
        try {
            mutableState.value = withContext(Dispatchers.IO) {
                val main = fileBytes(databaseFile) ?: return@withContext DatabaseSizeState.Unavailable
                val wal = fileBytes(File(databaseFile.path + "-wal")) ?: 0L
                val shm = fileBytes(File(databaseFile.path + "-shm")) ?: 0L
                DatabaseSizeState.Available(main + wal + shm)
            }
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            mutableState.value = DatabaseSizeState.Failed
        }
    }
}

private fun databaseFileBytes(file: File): Long? = try {
    val attributes = Files.readAttributes(file.toPath(), BasicFileAttributes::class.java)
    if (!attributes.isRegularFile) throw IOException("Database storage is not a regular file")
    attributes.size()
} catch (_: NoSuchFileException) { null }
