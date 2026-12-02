package cc.neonteam.e1547.settings

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.*
import androidx.test.core.app.ApplicationProvider
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.files.*
import cc.neonteam.e1547.core.identity.*
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.follows.FollowSync
import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.feature.settings.*
import cc.neonteam.e1547.feature.tasks.*
import java.io.File
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import org.junit.Assert.*
import org.junit.Test

class BackupServiceTest {
    @Test fun roundTripPreservesLargeTextAndUncertaintyButExcludesSecretsGrantsAndPrivacy(): Unit = runBlocking {
        withBackup { db, globals, _, service, vault, _ ->
            val original = db.identities().summaries().single().id
            val huge = "Native 🐾 日本語\n".repeat(100_000)
            db.identities().updatePreferences(AccountPreferences(original, homeTags = "cat", blacklist = huge, perPage = 64, writeHistory = false, trimHistory = true, pageSizeLocal = true))
            db.savedExpressions().save(SavedExpressionRecord(id = 1, identityId = original, expression = "cat", type = SavedExpressionType.NOTIFY, latest = 42, unseen = 7, thumbnail = "https://media.invalid/a.jpg?token=sensitive-media"))
            db.history().insert(HistoryRecord(1, original, 1, "https://example.invalid/posts/42", "Post", huge, "ITEMS", "POSTS", "[]"))
            db.tasks().insert(TaskRecord(id = 1, identityId = original, ownerHost = "https://example.invalid", ownerUsername = "reader", action = TaskAction.FAVORITE,
                postId = 42, createdAt = 1, batchId = "one", status = TaskStatus.UNCERTAIN, remoteAttempted = false))
            db.tasks().insert(TaskRecord(id = 2, identityId = original, ownerHost = "https://example.invalid", ownerUsername = "reader", action = TaskAction.UNFAVORITE,
                postId = 43, createdAt = 1, batchId = "one", status = TaskStatus.CANCELED, remoteAttempted = true))
            db.tasks().insert(TaskRecord(id = 3, identityId = original, ownerHost = "https://example.invalid", ownerUsername = "previous-reader", action = TaskAction.FAVORITE,
                postId = 44, createdAt = 1, batchId = "one", status = TaskStatus.PENDING))
            globals.downloadDirectory("content://synthetic/tree/pictures"); globals.secureDisplay(true); globals.incognitoKeyboard(true)
            val backup = service.snapshot()
            val encoded = BackupCodec.encode(backup)
            assertFalse(encoded.contains("test-key")); assertFalse(encoded.contains("fixture-cookie")); assertFalse(encoded.contains("X-Private"))
            assertFalse(encoded.contains("sensitive-media")); assertFalse(encoded.contains("content://")); assertFalse(encoded.contains("secureDisplay")); assertFalse(encoded.contains("biometric"))
            assertTrue(service.restore(BackupCodec.decode(encoded)))
            val owner = db.identities().summaries().single()
            assertNotEquals(original, owner.id); assertEquals("reader", owner.username)
            assertEquals(IdentitySecrets(), vault.open(owner.id, requireNotNull(db.identities().identity(owner.id)).encryptedSecrets))
            assertEquals(huge, db.identities().preferences(owner.id)?.blacklist); assertEquals(huge, db.history().all(owner.id).single().subtitle)
            assertEquals(7, db.savedExpressions().all(owner.id).single().unseen)
            val repository = IdentityRepository(db.identities(), vault, globals)
            repository.saveProfile(owner.id, e1547.api.ApiAccount(42, "reader", null, false, null, 75, 20, "Member"), owner.revision)
            assertEquals("Automatic profile refresh must not undo an explicitly chosen page size", 64, db.identities().preferences(owner.id)?.perPage)
            assertTrue(requireNotNull(db.identities().preferences(owner.id)).pageSizeLocal)
            val tasks = db.tasks().all(owner.id).associateBy { it.id }
            assertEquals(TaskStatus.PAUSED, tasks[1]?.status); assertTrue(requireNotNull(tasks[1]).needsReconciliation)
            assertEquals(TaskStatus.CANCELED, tasks[2]?.status); assertTrue(requireNotNull(tasks[2]).needsReconciliation)
            assertEquals("previous-reader", tasks[3]?.ownerUsername)
            assertEquals(TaskStatus.PAUSED, tasks[3]?.status)
            assertTrue(globals.settings.first().secureDisplay); assertTrue(globals.settings.first().incognitoKeyboard)
            assertNull(globals.settings.first().downloadDirectory); assertNull(db.restoreProjection().pending())
        }
    }
    @Test fun committedRoomReplacementSurvivesDataStoreFailureAndReplaysItsProjection(): Unit = runBlocking {
        withBackup { db, globals, backing, service, vault, failWrites ->
            globals.theme(ThemeMode.AMOLED); globals.secureDisplay(true)
            val backup = service.snapshot().copy(settings = service.snapshot().settings.copy(theme = "BLUE"))
            val old = db.identities().summaries().single().id
            failWrites.set(true)
            assertFalse(service.restore(backup))
            val committed = db.identities().summaries().single().id
            assertNotEquals(old, committed); assertTrue(service.state.value.committed); assertEquals(BackupError.FINALIZING, service.state.value.error)
            assertNotNull(db.restoreProjection().pending())
            assertEquals(committed, globals.settings.first().activeIdentity)
            assertEquals(IdentitySecrets(), vault.open(committed, requireNotNull(db.identities().identity(committed)).encryptedSecrets))
            // New preferences/controller objects simulate loss of the in-memory projection at process death.
            failWrites.set(false)
            val restartedGlobals = GlobalPreferences(backing)
            val restarted = this@BackupServiceTest.service(db, restartedGlobals, vault)
            assertTrue(restarted.recover())
            assertEquals(committed, restartedGlobals.settings.first().activeIdentity)
            assertEquals(ThemeMode.BLUE, restartedGlobals.settings.first().theme)
            assertTrue(restartedGlobals.settings.first().secureDisplay)
            assertNull(db.restoreProjection().pending())
        }
    }
    @Test fun invalidAndNewerBackupsCannotReplaceExistingRows(): Unit = runBlocking {
        withBackup { db, _, _, service, _, _ ->
            val before = db.identities().summaries()
            val backup = service.snapshot()
            val text = BackupCodec.encode(backup)
            try { BackupCodec.decode(text.replace("\"version\":1", "\"version\":999")); fail("Newer version accepted") }
            catch (expected: BackupException) { assertEquals(BackupError.NEWER_VERSION, expected.kind) }
            try { service.restore(backup.copy(identities = backup.identities + backup.identities.first())); fail("Duplicate identity accepted") }
            catch (expected: BackupException) { assertEquals(BackupError.INVALID, expected.kind) }
            assertEquals(before, db.identities().summaries()); assertNull(db.restoreProjection().pending())
        }
    }
    private fun service(db: AppDatabase, globals: GlobalPreferences, vault: SecretVault): BackupService {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val identities = IdentityRepository(db.identities(), vault, globals)
        val sessions = ApiSessionProvider()
        val tasks = TaskRunner(db, identities, globals, DownloadService(context), MediaExporter(context), PostWriteLocks(), sessions, PostsRepository())
        return BackupService(context, db, globals, vault, sessions, FollowSync(db, identities), tasks)
    }
    private suspend fun withBackup(block: suspend (AppDatabase, GlobalPreferences, DataStore<Preferences>, BackupService, SecretVault, AtomicBoolean) -> Unit) {
        val context = ApplicationProvider.getApplicationContext<Context>(); val name = "backup-${UUID.randomUUID()}"
        val file = File(context.cacheDir, "$name.preferences_pb"); val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val backing = PreferenceDataStoreFactory.create(scope = scope, produceFile = { file })
        val failWrites = AtomicBoolean(false)
        val store = object : DataStore<Preferences> {
            override val data = backing.data
            override suspend fun updateData(transform: suspend (Preferences) -> Preferences): Preferences {
                if (failWrites.get()) throw java.io.IOException("synthetic preferences failure")
                return backing.updateData(transform)
            }
        }
        val globals = GlobalPreferences(store); val db = AppDatabase.open(context, "$name.db"); val vault = SecretVault()
        try {
            db.identities().create(IdentityRecord("original", "https://example.invalid", "reader", vault.seal("original", IdentitySecrets("test-key", "cf_clearance=fixture-cookie", mapOf("X-Private" to "secret-header")))), AccountPreferences("original"))
            globals.activate("original"); globals.finishOnboarding()
            block(db, globals, backing, service(db, globals, vault), vault, failWrites)
        } finally { scope.cancel(); scope.coroutineContext.job.join(); db.close(); context.deleteDatabase("$name.db"); file.delete() }
    }
}
