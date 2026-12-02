package cc.neonteam.e1547.tasks

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.test.core.app.ApplicationProvider
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.files.*
import cc.neonteam.e1547.core.identity.*
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.feature.tasks.*
import java.io.Closeable
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Callable
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.Executors
import kotlin.concurrent.thread
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.junit.Assert.*
import org.junit.Test

/** The directory is granted once through the real DocumentsUI during this emulator acceptance run. */
class DownloadSafTest {
    private suspend fun withDownloads(block: suspend (AppDatabase, TaskRunner, DownloadService, String) -> Unit) {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val directory = requireNotNull(GlobalPreferences(context).settings.first().downloadDirectory) { "Use the app's real folder picker before this SAF gate" }
        assertTrue(MediaExporter(context).hasGrant(directory))
        val name = "download-${UUID.randomUUID()}"; val file = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
        val root = File(context.cacheDir, "$name-files").apply { mkdirs() }
        val storage = object : android.content.ContextWrapper(context) { override fun getFilesDir(): File = root }
        val db = AppDatabase.open(context, "$name.db"); val sessions = ApiSessionProvider(); val vault = SecretVault(); val downloads = DownloadService(storage)
        try {
            globals.downloadDirectory(directory)
            db.identities().create(IdentityRecord("fixture", "https://example.invalid", encryptedSecrets = vault.seal("fixture", IdentitySecrets())), AccountPreferences("fixture"))
            val runner = TaskRunner(db, IdentityRepository(db.identities(), vault, globals), globals, downloads, MediaExporter(context), PostWriteLocks(), sessions, PostsRepository())
            block(db, runner, downloads, directory)
        } finally {
            db.tasks().all("fixture").forEach { row -> row.outputUri?.let { runCatching { DocumentsContract.deleteDocument(context.contentResolver, Uri.parse(it)) } }; downloads.remove(row.id) }
            scope.cancel(); scope.coroutineContext.job.join(); db.close(); context.deleteDatabase("$name.db"); file.delete(); root.deleteRecursively(); sessions.invalidate()
        }
    }
    @Test fun concurrentFirstTransferPathsAcceptDirectoryCreatedByAnotherLane() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val root = File(context.cacheDir, "first-transfers-${UUID.randomUUID()}").apply { mkdirs() }
        val lanes = Executors.newFixedThreadPool(4)
        try {
            repeat(32) { round ->
                val storage = File(root, "$round").apply { mkdirs() }
                val wrapper = object : android.content.ContextWrapper(context) { override fun getFilesDir(): File = storage }
                val downloads = DownloadService(wrapper)
                val ready = CyclicBarrier(4)
                val results = lanes.invokeAll((0..3).map { id -> Callable {
                    ready.await(10, TimeUnit.SECONDS)
                    runCatching { downloads.file(id.toLong()) }
                } }).map { it.get() }
                assertTrue("All first transfer paths must survive concurrent directory creation: $results", results.all { it.isSuccess })
                assertEquals((0..3).map { File(storage, "transfers/$it.original") }, results.map { it.getOrThrow() })
                assertTrue(File(storage, "transfers").isDirectory)
            }
        } finally { lanes.shutdownNow(); root.deleteRecursively() }
    }
    @Test fun fourTransfersRunTogetherAndPublishExactOriginalBytesThroughPersistedSafGrant(): Unit = runBlocking {
        val release = CountDownLatch(1); val entered = CountDownLatch(4)
        val bytes = ByteArray(192 * 1024) { (it % 251).toByte() }
        TransferServer { output -> entered.countDown(); release.await(10, TimeUnit.SECONDS); output(bytes, false) }.use { server ->
            withDownloads { db, runner, _, _ ->
                val prefix = "native-saf-${UUID.randomUUID()}"
                val ids = (0..4).map { index -> db.tasks().insert(TaskRecord(id = 900_000_000L + index, identityId = "fixture", ownerHost = "https://example.invalid", ownerUsername = "",
                    action = TaskAction.DOWNLOAD, postId = index + 1L, createdAt = System.currentTimeMillis(), batchId = prefix,
                    fileUrl = "${server.url}/$index.bin", fileName = "$prefix-$index.bin")) }
                val work = async(Dispatchers.Default) { runner.drain() }
                try {
                    assertTrue(withContext(Dispatchers.IO) { entered.await(10, TimeUnit.SECONDS) })
                    assertEquals("The fifth transfer remains queued while four are blocked", 4, server.requests.size)
                    assertEquals(4, ids.count { db.tasks().find(it)?.status == TaskStatus.RUNNING })
                } finally { release.countDown() }
                withTimeout(30_000) { work.await() }
                val rows = ids.map { requireNotNull(db.tasks().find(it)) }
                assertEquals("Every queued transfer must request bytes; rows=${rows.map { Triple(it.id, it.status, it.error) }}", 5, server.requests.size)
                val context = ApplicationProvider.getApplicationContext<Context>()
                ids.forEach { id ->
                    val task = requireNotNull(db.tasks().find(id))
                    assertEquals(TaskStatus.COMPLETED, task.status); assertEquals(bytes.size.toLong(), task.bytesDone)
                    val output = Uri.parse(requireNotNull(task.outputUri))
                    assertArrayEquals(bytes, context.contentResolver.openInputStream(output)!!.use { it.readBytes() })
                    assertNull(task.temporaryUri)
                }
            }
        }
    }
    @Test fun truncatedStreamAndCancellationNeverPublishAFileOrBecomeCompleted(): Unit = runBlocking {
        val bytes = ByteArray(128 * 1024) { 7 }
        TransferServer { output -> output(bytes, true) }.use { server -> withDownloads { db, runner, downloads, _ ->
            val id = db.tasks().insert(TaskRecord(id = 900_000_100, identityId = "fixture", ownerHost = "https://example.invalid", ownerUsername = "",
                action = TaskAction.DOWNLOAD, postId = 1, createdAt = System.currentTimeMillis(), batchId = "truncated", fileUrl = server.url, fileName = "native-truncated-${UUID.randomUUID()}.bin"))
            runner.drain()
            val row = requireNotNull(db.tasks().find(id)); assertEquals(TaskStatus.FAILED, row.status); assertNull(row.outputUri); assertNull(row.temporaryUri)
            assertFalse(downloads.file(id).exists())
        } }
        for (cancelInUi in listOf(true, false)) {
            val entered = CountDownLatch(1); val release = CountDownLatch(1)
            TransferServer { output -> entered.countDown(); release.await(10, TimeUnit.SECONDS); output(bytes, false) }.use { server -> withDownloads { db, runner, downloads, _ ->
                val id = db.tasks().insert(TaskRecord(id = 900_000_101, identityId = "fixture", ownerHost = "https://example.invalid", ownerUsername = "",
                    action = TaskAction.DOWNLOAD, postId = 1, createdAt = System.currentTimeMillis(), batchId = "cancel", fileUrl = server.url, fileName = "native-canceled-${UUID.randomUUID()}.bin"))
                val work = launch(Dispatchers.Default) { runner.drain() }
                try {
                    assertTrue(withContext(Dispatchers.IO) { entered.await(10, TimeUnit.SECONDS) })
                    if (cancelInUi) { db.tasks().cancel("fixture", id, System.currentTimeMillis()); runner.cancel(id) } else work.cancel()
                    withTimeout(5_000) { work.join() }
                    val row = requireNotNull(db.tasks().find(id))
                    assertEquals(if (cancelInUi) TaskStatus.CANCELED else TaskStatus.FAILED, row.status)
                    if (!cancelInUi) assertEquals(TaskError.INTERRUPTED, row.error)
                    assertFalse(row.needsReconciliation); assertNull(row.outputUri); assertNull(row.temporaryUri)
                    assertFalse(downloads.file(id).exists())
                } finally { release.countDown() }
            } }
        }
    }
    @Test fun localWriteFailureIsReportedAsStorageRatherThanNetwork(): Unit = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val root = File(context.cacheDir, "readonly-${UUID.randomUUID()}").apply { mkdirs() }
        val directory = File(root, "transfers").apply { mkdirs() }
        val wrapper = object : android.content.ContextWrapper(context) { override fun getFilesDir(): File = root }
        val downloads = DownloadService(wrapper)
        TransferServer { output -> output(byteArrayOf(1, 2, 3), false) }.use { server ->
            try {
                assertTrue(directory.setWritable(false, false))
                val task = TaskRecord(id = 900_000_102, identityId = "fixture", ownerHost = server.url, ownerUsername = "", action = TaskAction.DOWNLOAD,
                    postId = 1, createdAt = System.currentTimeMillis(), batchId = "storage", fileUrl = server.url, fileName = "42.bin")
                try { downloads.fetch(task, e1547.api.ApiSessionConfig(server.url, APP_USER_AGENT, null, null, null, emptyMap())) { _, _ -> }; fail("Read-only destination accepted") }
                catch (expected: TaskException) { assertEquals(TaskError.STORAGE, expected.reason) }
            } finally { directory.setWritable(true, true); root.deleteRecursively() }
        }
    }
    private class TransferServer(private val serve: (((ByteArray, Boolean) -> Unit)) -> Unit) : Closeable {
        private val server = ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"))
        val url = "http://127.0.0.1:${server.localPort}"
        val requests = CopyOnWriteArrayList<String>()
        private val clients = CopyOnWriteArrayList<java.net.Socket>()
        private val accept = thread(isDaemon = true) {
            while (!server.isClosed) try {
                val socket = server.accept(); clients += socket
                thread(isDaemon = true) {
                    try { socket.use { client ->
                        client.soTimeout = 15_000
                        val reader = client.getInputStream().bufferedReader()
                        requests += requireNotNull(reader.readLine())
                        while (!reader.readLine().isNullOrEmpty()) { }
                        serve { bytes, truncated ->
                            client.getOutputStream().apply {
                                write("HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: ${bytes.size}\r\nConnection: close\r\n\r\n".toByteArray())
                                write(bytes, 0, if (truncated) bytes.size / 2 else bytes.size); flush()
                            }
                        }
                    } } catch (_: java.io.IOException) { } finally { clients.remove(socket) }
                }
            } catch (_: java.io.IOException) { }
        }
        override fun close() { server.close(); clients.forEach { runCatching { it.close() } }; accept.join(1_000) }
    }
}
