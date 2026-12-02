package cc.neonteam.e1547.tasks

import android.content.Context
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.test.core.app.ApplicationProvider
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.files.*
import cc.neonteam.e1547.core.identity.*
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.feature.tasks.*
import cc.neonteam.e1547.probe.*
import java.io.File
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test

class TaskQueueTest {
    private suspend fun withQueue(server: LoopbackServer, block: suspend (AppDatabase, TaskRunner, ApiSessionProvider) -> Unit) {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val name = "queue-${UUID.randomUUID()}"
        val file = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
        val database = AppDatabase.open(context, "$name.db")
        val sessions = ApiSessionProvider()
        try {
            val vault = SecretVault()
            database.identities().create(IdentityRecord("fixture", server.baseUrl, "reader", vault.seal("fixture", IdentitySecrets(apiKey = "test-key"))), AccountPreferences("fixture"))
            block(database, TaskRunner(database, IdentityRepository(database.identities(), vault, globals), globals,
                DownloadService(context), MediaExporter(context), PostWriteLocks(), sessions, PostsRepository()), sessions)
        } finally { sessions.invalidate(); scope.cancel(); scope.coroutineContext.job.join(); database.close(); context.deleteDatabase("$name.db"); file.delete() }
    }
    private fun row(server: LoopbackServer, action: TaskAction = TaskAction.FAVORITE, post: Long = 42) = TaskRecord(identityId = "fixture", ownerHost = server.baseUrl,
        ownerUsername = "reader", action = action, postId = post, createdAt = 1, batchId = "batch")
    private fun post(favorite: Boolean, known: Boolean) = """{"post":{"id":42,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":null,"width":640,"height":480},"preview":{"jpg":null}},"tags":{"general":["cat"]},"rating":"s","stats":{"score":{"total":20},"fav_count":0${if (known) ",\"is_favorited\":$favorite" else ""}},"uploader_id":1,"pools":[],"flags":{"deleted":false}}}"""

    @Test fun unknownReadbackNeverWritesAndNeedsAnotherExplicitRetryAfterKnownMismatch(): Unit = runBlocking {
        for (action in listOf(TaskAction.FAVORITE, TaskAction.UNFAVORITE)) {
            val favorite = AtomicBoolean(action == TaskAction.UNFAVORITE)
            val known = AtomicBoolean(false)
            val writes = AtomicInteger()
            LoopbackServer { request ->
                if (request.method != "GET") { writes.incrementAndGet(); favorite.set(action == TaskAction.FAVORITE); ProbeResponse("{}".toByteArray()) }
                else ProbeResponse(post(favorite.get(), known.get()).toByteArray())
            }.use { server -> withQueue(server) { db, runner, _ ->
                val id = db.tasks().insert(row(server, action))
                runner.drain()
                assertEquals(TaskStatus.UNCERTAIN, db.tasks().find(id)?.status); assertEquals(0, writes.get())
                try { runner.reconcile("fixture", id); fail("Unknown must remain uncertain") } catch (expected: TaskException) { assertEquals(TaskError.UNKNOWN_RESULT, expected.reason) }
                known.set(true)
                runner.drain(); assertEquals(0, writes.get())
                runner.reconcile("fixture", id)
                assertEquals(TaskStatus.FAILED, db.tasks().find(id)?.status)
                runner.drain(); assertEquals(0, writes.get())
                val retried = requireNotNull(db.tasks().retry("fixture", id, "retry", true, 2))
                runner.drain()
                assertEquals(1, writes.get()); assertEquals(TaskStatus.COMPLETED, db.tasks().find(retried)?.status)
                assertEquals(true, db.tasks().find(retried)?.remoteApplied)
            } }
        }
    }
    @Test fun cancelAfterServerCommitKeepsUnknownOutcomeUntilExplicitReadbackWithoutReplaying(): Unit = runBlocking {
        for (cancelInUi in listOf(true, false)) {
            val committed = CountDownLatch(1); val release = CountDownLatch(1); val favorite = AtomicBoolean(false); val writes = AtomicInteger()
            LoopbackServer { request ->
                if (request.method != "GET") { writes.incrementAndGet(); favorite.set(true); committed.countDown(); release.await(10, TimeUnit.SECONDS); ProbeResponse("{}".toByteArray()) }
                else ProbeResponse(post(favorite.get(), true).toByteArray())
            }.use { server -> withQueue(server) { db, runner, _ ->
                val id = db.tasks().insert(row(server))
                val work = launch(Dispatchers.Default) { runner.drain() }
                try {
                    assertTrue(withContext(Dispatchers.IO) { committed.await(10, TimeUnit.SECONDS) })
                    if (cancelInUi) { db.tasks().cancel("fixture", id, System.currentTimeMillis()); runner.cancel(id) } else work.cancel()
                    withTimeout(5_000) { work.join() }
                    assertEquals(if (cancelInUi) TaskStatus.CANCELED else TaskStatus.UNCERTAIN, db.tasks().find(id)?.status)
                    assertTrue(requireNotNull(db.tasks().find(id)).needsReconciliation)
                } finally { release.countDown() }
                runner.drain(); assertEquals(1, writes.get())
                runner.reconcile("fixture", id)
                assertEquals(if (cancelInUi) TaskStatus.CANCELED else TaskStatus.COMPLETED, db.tasks().find(id)?.status)
                assertEquals(true, db.tasks().find(id)?.remoteApplied); assertEquals(1, writes.get())
            } }
        }
    }
    @Test fun optionalVoteFailureDoesNotFailFavoriteAndActiveAccountSwitchCannotChangeOwner(): Unit = runBlocking {
        val writes = AtomicInteger(); val votes = AtomicInteger(); val authorizations = mutableListOf<String?>()
        LoopbackServer { request ->
            authorizations += request.headers["authorization"]
            when {
                request.path.contains("votes") -> { votes.incrementAndGet(); ProbeResponse("{}".toByteArray(), status = "503 Unavailable") }
                request.method != "GET" -> { writes.incrementAndGet(); ProbeResponse("{}".toByteArray()) }
                else -> ProbeResponse(post(false, true).toByteArray())
            }
        }.use { server -> withQueue(server) { db, runner, sessions ->
            sessions.replace(IdentitySummary("different", server.baseUrl + "/other", "other", 0), IdentitySecrets(apiKey = "other-key"))
            val id = db.tasks().insert(row(server).copy(upvoteAfterFavorite = true))
            runner.drain()
            assertEquals(TaskStatus.COMPLETED, db.tasks().find(id)?.status); assertEquals(1, writes.get()); assertEquals(1, votes.get())
            assertEquals(setOf("Basic cmVhZGVyOnRlc3Qta2V5"), authorizations.toSet())
        } }
    }
    @Test fun fifoClaimsRecoveryRetryClearAndCascadeAreTransactional(): Unit = runBlocking {
        LoopbackServer { ProbeResponse("{}".toByteArray()) }.use { server -> withQueue(server) { db, _, _ ->
            val dao = db.tasks()
            val ids = dao.enqueue((1..8).map { row(server, TaskAction.DOWNLOAD, it.toLong()).copy(createdAt = it.toLong()) })
            assertEquals(ids.first(), dao.claimNext(true)?.id)
            val claims = coroutineScope { List(12) { async(Dispatchers.Default) { dao.claimNext(true)?.id } }.awaitAll().filterNotNull() }
            assertEquals(ids.drop(1).toSet(), claims.toSet()); assertEquals(7, claims.size)
            val uncertain = dao.insert(row(server).copy(status = TaskStatus.RUNNING, remoteAttempted = true, workToken = "x"))
            val accepted = dao.insert(row(server).copy(status = TaskStatus.RUNNING, remoteAttempted = true, remoteApplied = true, workToken = "y"))
            val saving = dao.insert(row(server, TaskAction.DOWNLOAD).copy(status = TaskStatus.PUBLISHING, workToken = "z"))
            dao.recover()
            assertTrue(ids.all { dao.find(it)?.status == TaskStatus.PENDING })
            assertEquals(TaskStatus.UNCERTAIN, dao.find(uncertain)?.status); assertEquals(TaskStatus.COMPLETED, dao.find(accepted)?.status)
            assertEquals(TaskStatus.UNCERTAIN, dao.find(saving)?.status)
            assertNull(dao.retry("fixture", uncertain, "retry", true, 10))
            val failed = dao.insert(row(server).copy(status = TaskStatus.FAILED, error = TaskError.AUTHENTICATION))
            val retry = requireNotNull(dao.retry("fixture", failed, "retry", true, 11))
            assertNull(dao.find(failed)); assertEquals(TaskStatus.PENDING, dao.find(retry)?.status)
            dao.cancel("fixture", retry, 12); dao.clearDone("fixture")
            assertNull(dao.find(retry)); assertNotNull(dao.find(uncertain))
            db.identities().deleteIdentity("fixture"); assertTrue(dao.all("fixture").isEmpty())
        } }
    }
    @Test fun enqueueAndRetrySkipALaneThatAlreadyQueuesTheSameAction(): Unit = runBlocking {
        LoopbackServer { ProbeResponse("{}".toByteArray()) }.use { server -> withQueue(server) { db, _, _ ->
            val dao = db.tasks()
            assertEquals(3, dao.enqueue(listOf(row(server), row(server, TaskAction.DOWNLOAD), row(server, TaskAction.UNFAVORITE))).size)
            assertEquals(1, dao.enqueue(listOf(row(server, TaskAction.UNFAVORITE), row(server, TaskAction.DOWNLOAD), row(server, TaskAction.FAVORITE))).size)
            val failed = dao.insert(row(server, TaskAction.DOWNLOAD).copy(status = TaskStatus.FAILED, error = TaskError.NETWORK))
            assertNull(dao.retry("fixture", failed, "retry", true, 2)); assertNull(dao.find(failed))
            assertEquals(listOf(TaskAction.FAVORITE, TaskAction.DOWNLOAD, TaskAction.UNFAVORITE, TaskAction.FAVORITE), dao.all("fixture").sortedBy { it.id }.map { it.action })
        } }
    }
    @Test fun aDownloadJoiningALaneThatWaitsForAFolderAsksForTheFolderAgain(): Unit = runBlocking {
        LoopbackServer { ProbeResponse("{}".toByteArray()) }.use { server -> withQueue(server) { db, runner, sessions ->
            val context = ApplicationProvider.getApplicationContext<Context>()
            val name = "queue-${UUID.randomUUID()}"
            val file = File(context.cacheDir, "$name.preferences_pb")
            val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
            try {
                val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
                val repository = TaskRepository(db, globals, MediaExporter(context), runner, TaskScheduler(context))
                // The picker that set this row waiting died with its process, so no folder request is pending.
                val waiting = db.tasks().insert(row(server, TaskAction.DOWNLOAD).copy(status = TaskStatus.WAITING_FOLDER))
                assertNull(repository.folderRequest.value)
                val ids = repository.enqueue(IdentitySummary("fixture", server.baseUrl, "reader", 0),
                    listOf(e1547.api.ApiPost(42, null, null, emptyList())), TaskAction.DOWNLOAD)
                assertTrue("The same download joins the waiting lane", ids.isEmpty())
                assertEquals("Tapping Download again reopens the folder picker", FolderRequest("fixture", listOf(waiting)), repository.folderRequest.value)
            } finally { scope.cancel(); scope.coroutineContext.job.join(); file.delete() }
        } }
    }
    @Test fun missingFolderAndCanceledPickerFailWithoutStartingAnyTransfer(): Unit = runBlocking {
        val requests = AtomicInteger()
        LoopbackServer { requests.incrementAndGet(); ProbeResponse(byteArrayOf(1)) }.use { server -> withQueue(server) { db, runner, _ ->
            val id = db.tasks().insert(row(server, TaskAction.DOWNLOAD).copy(fileUrl = server.baseUrl + "/original.jpg", fileName = "42.jpg"))
            runner.drain()
            assertEquals(TaskStatus.FAILED, db.tasks().find(id)?.status); assertEquals(TaskError.FOLDER_REQUIRED, db.tasks().find(id)?.error)
            assertEquals(0, requests.get())
            val retry = requireNotNull(db.tasks().retry("fixture", id, "retry", false, System.currentTimeMillis()))
            assertEquals(TaskStatus.WAITING_FOLDER, db.tasks().find(retry)?.status)
            db.tasks().folderCanceled("different-owner", listOf(retry), System.currentTimeMillis())
            assertEquals(TaskStatus.WAITING_FOLDER, db.tasks().find(retry)?.status)
            db.tasks().folderCanceled("fixture", listOf(retry), System.currentTimeMillis())
            assertEquals(TaskStatus.FAILED, db.tasks().find(retry)?.status); assertEquals(0, requests.get())
        } }
    }

    @Test fun editingAnIdentityCannotReattributeItsPreviouslyQueuedMutation(): Unit = runBlocking {
        val requests = AtomicInteger()
        LoopbackServer { requests.incrementAndGet(); ProbeResponse("{}".toByteArray()) }.use { server -> withQueue(server) { db, runner, _ ->
            val id = db.tasks().insert(row(server).copy(ownerUsername = "previous-reader"))
            runner.drain()
            assertEquals(TaskStatus.FAILED, db.tasks().find(id)?.status)
            assertEquals(TaskError.OWNER_CHANGED, db.tasks().find(id)?.error)
            assertEquals(0, requests.get())
        } }
    }

}
