package cc.neonteam.e1547.settings

import cc.neonteam.e1547.feature.settings.DatabaseSizeService
import cc.neonteam.e1547.feature.settings.DatabaseSizeState
import java.io.File
import java.nio.file.Files
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class DatabaseSizeTest {
    @Test fun countsOnlyConfiguredDatabaseAndSidecarsWithoutModifyingThem(): Unit = runBlocking {
        val root = Files.createTempDirectory("database-size-test").toFile()
        try {
            val main = File(root, "private.db").apply { writeBytes(ByteArray(2048) { 1 }) }
            val wal = File(root, "private.db-wal").apply { writeBytes(ByteArray(1024) { 2 }) }
            val shm = File(root, "private.db-shm").apply { writeBytes(ByteArray(512) { 3 }) }
            File(root, "other.db").writeBytes(ByteArray(8192))
            File(root, "backup.json").writeBytes(ByteArray(8192))
            File(root, "image.jpg").writeBytes(ByteArray(8192))
            val service = DatabaseSizeService(main)
            assertEquals(DatabaseSizeState.Loading, service.state.value)
            service.measure()
            assertEquals(DatabaseSizeState.Available(3584), service.state.value)
            assertArrayEquals(ByteArray(2048) { 1 }, main.readBytes())
            assertArrayEquals(ByteArray(1024) { 2 }, wal.readBytes())
            assertArrayEquals(ByteArray(512) { 3 }, shm.readBytes())
            wal.delete(); shm.delete()
            service.measure()
            assertEquals(DatabaseSizeState.Available(2048), service.state.value)
        } finally { root.deleteRecursively() }
    }

    @Test fun missingMainIsUnavailableAndExistingEmptyMainHasARealZeroSize(): Unit = runBlocking {
        val root = Files.createTempDirectory("database-size-missing").toFile()
        try {
            val main = File(root, "private.db")
            val sidecar = File(root, "private.db-wal").apply { writeBytes(ByteArray(1024)) }
            val service = DatabaseSizeService(main)
            service.measure()
            assertEquals(DatabaseSizeState.Unavailable, service.state.value)
            sidecar.delete(); main.writeBytes(byteArrayOf())
            service.measure()
            assertEquals(DatabaseSizeState.Available(0), service.state.value)
        } finally { root.deleteRecursively() }
    }

    @Test fun metadataFailurePublishesNoPartialTotalAndCanRetryOffTheCallingThread(): Unit = runBlocking {
        val root = Files.createTempDirectory("database-size-failure").toFile()
        try {
            val caller = Thread.currentThread()
            var fail = true
            val service = DatabaseSizeService(File(root, "private.db")) { file ->
                assertNotSame("File metadata must be measured off the caller thread", caller, Thread.currentThread())
                when {
                    file.name.endsWith("-wal") && fail -> throw SecurityException("Synthetic metadata failure")
                    file.name.endsWith(".db") -> 4096L
                    else -> null
                }
            }
            service.measure()
            assertEquals(DatabaseSizeState.Failed, service.state.value)
            fail = false
            service.measure()
            assertEquals(DatabaseSizeState.Available(4096), service.state.value)
        } finally { root.deleteRecursively() }
    }
}
