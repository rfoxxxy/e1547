package cc.neonteam.e1547.follows

import android.content.Context
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.test.core.app.ApplicationProvider
import cc.neonteam.e1547.core.identity.*
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.follows.FollowSync
import cc.neonteam.e1547.probe.*
import java.io.File
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.junit.Assert.*
import org.junit.Test

class FollowSyncTest {
    private suspend fun withSync(server: LoopbackServer, block: suspend (AppDatabase, FollowSync) -> Unit) {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val name = "sync-${UUID.randomUUID()}"
        val file = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
        val database = AppDatabase.open(context, "$name.db")
        try {
            val vault = SecretVault()
            database.identities().create(IdentityRecord("fixture", server.baseUrl, encryptedSecrets = vault.seal("fixture", IdentitySecrets())), AccountPreferences("fixture", blacklist = "gore"))
            block(database, FollowSync(database, IdentityRepository(database.identities(), vault, globals)))
        } finally { scope.cancel(); scope.coroutineContext.job.join(); database.close(); context.deleteDatabase("$name.db"); file.delete() }
    }
    @Test fun aliasesBaselineDeltasAndInactivePoolArePersistedWithoutDuplicateAlerts(): Unit = runBlocking {
        val round = AtomicInteger(10)
        val poolReads = AtomicInteger()
        LoopbackServer { request ->
            val uri = android.net.Uri.parse(request.path)
            when (uri.path) {
                "/tag_aliases.json" -> ProbeResponse("""[{"id":1,"antecedent_name":"old","consequent_name":"wrong","status":"deleted"},{"id":2,"antecedent_name":"old","consequent_name":"new","status":"active"}]""".toByteArray())
                "/pools/7.json" -> { poolReads.incrementAndGet(); ProbeResponse("""{"id":7,"name":"Inactive_pool","post_ids":[10],"is_active":false}""".toByteArray()) }
                else -> ProbeResponse("{\"posts\":[${post(round.get(), "new")},${post(9, "gore")}]}".toByteArray())
            }
        }.use { server -> withSync(server) { db, sync ->
            db.savedExpressions().save(SavedExpressionRecord(identityId = "fixture", expression = "old", type = SavedExpressionType.NOTIFY))
            db.savedExpressions().save(SavedExpressionRecord(identityId = "fixture", expression = "pool:7", type = SavedExpressionType.UPDATE))
            sync.refresh("fixture")
            val baseline = requireNotNull(db.savedExpressions().find("fixture", "old"))
            assertEquals("new", baseline.alias); assertEquals(10L, baseline.latest); assertEquals(0, baseline.unseen)
            assertTrue(db.followNotifications().pending().isEmpty())
            assertEquals(SavedExpressionType.BOOKMARK, db.savedExpressions().find("fixture", "pool:7")?.type)
            round.set(11); sync.refresh("fixture", true)
            assertEquals(1, db.savedExpressions().find("fixture", "old")?.unseen)
            assertEquals(1, db.followNotifications().pending().single().delta)
            sync.refresh("fixture", true)
            assertEquals(1, db.savedExpressions().find("fixture", "old")?.unseen)
            assertEquals(1, db.followNotifications().pending().single().delta)
            assertEquals(1, poolReads.get())
        } }
    }
    @Test fun cancellationAfterRequestStartsCannotCommitALateResponse(): Unit = runBlocking {
        val requested = CountDownLatch(1)
        val release = CountDownLatch(1)
        LoopbackServer {
            requested.countDown(); release.await(10, TimeUnit.SECONDS)
            ProbeResponse("{\"posts\":[${post(99, "cat")}] }".toByteArray())
        }.use { server -> withSync(server) { db, sync ->
            db.savedExpressions().save(SavedExpressionRecord(identityId = "fixture", expression = "cat", type = SavedExpressionType.NOTIFY, latest = 10))
            val job = launch(Dispatchers.Default) { sync.refresh("fixture") }
            assertTrue(withContext(Dispatchers.IO) { requested.await(10, TimeUnit.SECONDS) })
            sync.cancel("fixture"); release.countDown(); job.join()
            assertEquals(10L, db.savedExpressions().find("fixture", "cat")?.latest)
            assertNull(db.savedExpressions().find("fixture", "cat")?.updatedAt)
            assertTrue(db.followNotifications().pending().isEmpty())
        } }
    }
    @Test fun responseRebasesAConcurrentVisitAndUsesTheLatestBlacklist(): Unit = runBlocking {
        for (blocked in listOf(false, true)) {
            val requested = CountDownLatch(1); val release = CountDownLatch(1)
            LoopbackServer {
                requested.countDown(); release.await(10, TimeUnit.SECONDS)
                ProbeResponse("{\"posts\":[${post(11, "cat")}] }".toByteArray())
            }.use { server -> withSync(server) { db, sync ->
                db.savedExpressions().save(SavedExpressionRecord(identityId = "fixture", expression = "cat", type = SavedExpressionType.NOTIFY, latest = 10, unseen = 3))
                val job = async(Dispatchers.Default) { sync.refresh("fixture") }
                assertTrue(withContext(Dispatchers.IO) { requested.await(10, TimeUnit.SECONDS) })
                cc.neonteam.e1547.feature.follows.FollowRepository(db).read("fixture", "cat")
                if (blocked) db.identities().updatePreferences(requireNotNull(db.identities().preferences("fixture")).copy(blacklist = "cat"))
                release.countDown(); job.await()
                val current = requireNotNull(db.savedExpressions().find("fixture", "cat"))
                assertEquals(if (blocked) 10L else 11L, current.latest)
                assertEquals(if (blocked) 0 else 1, current.unseen)
                val event = db.followNotifications().pending().single()
                assertEquals(if (blocked) 0 else 1, event.unseen)
                assertEquals(if (blocked) 0 else 1, event.delta)
            } }
        }
    }

    @Test fun cancellingTheDisplayedBackgroundIdentityStillAllowsOtherAccountsToSync(): Unit = runBlocking {
        val requested = CountDownLatch(1); val release = CountDownLatch(1)
        LoopbackServer { request ->
            if (!request.path.startsWith("/other/")) { requested.countDown(); release.await(10, TimeUnit.SECONDS) }
            ProbeResponse("{\"posts\":[${post(99, "cat")}] }".toByteArray())
        }.use { server -> withSync(server) { db, sync ->
            db.savedExpressions().save(SavedExpressionRecord(identityId = "fixture", expression = "cat", type = SavedExpressionType.NOTIFY, latest = 10))
            db.identities().create(IdentityRecord("other", server.baseUrl + "/other", encryptedSecrets = SecretVault().seal("other", IdentitySecrets())), AccountPreferences("other"))
            db.savedExpressions().save(SavedExpressionRecord(identityId = "other", expression = "cat", type = SavedExpressionType.NOTIFY))
            val worker = async(Dispatchers.Default) { sync.all() }
            assertTrue(withContext(Dispatchers.IO) { requested.await(10, TimeUnit.SECONDS) })
            sync.cancel("fixture"); release.countDown(); worker.await()
            assertEquals(10L, db.savedExpressions().find("fixture", "cat")?.latest)
            assertEquals(99L, db.savedExpressions().find("other", "cat")?.latest)
            assertEquals(0, db.savedExpressions().find("other", "cat")?.unseen)
        } }
    }

    @Test fun aFollowAddedDuringAnActiveSyncIsPickedUpByOneQueuedRefresh(): Unit = runBlocking {
        val requested = CountDownLatch(1); val release = CountDownLatch(1); val calls = AtomicInteger()
        LoopbackServer { request ->
            if (calls.incrementAndGet() == 1) { requested.countDown(); release.await(10, TimeUnit.SECONDS) }
            val query = android.net.Uri.parse(request.path).getQueryParameter("tags").orEmpty()
            ProbeResponse("{\"posts\":[${post(99, if ("dog" in query) "dog" else "cat")}] }".toByteArray())
        }.use { server -> withSync(server) { db, sync ->
            db.savedExpressions().save(SavedExpressionRecord(identityId = "fixture", expression = "cat", type = SavedExpressionType.UPDATE))
            sync.start("fixture")
            assertTrue(withContext(Dispatchers.IO) { requested.await(10, TimeUnit.SECONDS) })
            db.savedExpressions().save(SavedExpressionRecord(identityId = "fixture", expression = "dog", type = SavedExpressionType.UPDATE))
            sync.start("fixture"); sync.start("fixture")
            release.countDown()
            withTimeout(10_000) { db.savedExpressions().observe("fixture").first { it.size == 2 && it.all { row -> row.updatedAt != null } } }
            assertEquals(2, calls.get())
            sync.cancel("fixture")
        } }
    }

    private fun post(id: Int, tag: String) = """{"id":$id,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":null,"width":640,"height":480},"preview":{"jpg":null}},"tags":{"general":["$tag"]},"rating":"s","stats":{"score":{"total":20},"fav_count":0},"uploader_id":1,"pools":[],"flags":{"deleted":false}}"""
}
