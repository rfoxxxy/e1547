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
import java.io.File
import java.security.MessageDigest
import java.util.UUID
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.junit.Assert.*
import org.junit.Test

class FileArtifactRecoveryTest {
    @Test fun interruptedReplacementRestoresPreviousBytesAfterTaskOrAccountRecordsDisappear(): Unit = runBlocking {
        for (operation in listOf("dismiss", "delete", "restore")) withFixture { context, db, runner, exporter, directory, source, globals ->
            val old = "previous user file".toByteArray(); val replacement = "new downloaded file".toByteArray()
            val name = "native-recovery-${UUID.randomUUID()}.bin"
            val original = requireNotNull(DocumentsContract.createDocument(context.contentResolver, Uri.parse(directory), "application/octet-stream", name))
            context.contentResolver.openOutputStream(original, "wt")!!.use { it.write(old) }
            source.writeBytes(replacement)
            val id = db.tasks().insert(task(directory, name))
            val claimed = requireNotNull(db.tasks().claimNext(true)); assertEquals(id, claimed.id)
            val token = requireNotNull(claimed.workToken); val hash = sha(replacement)
            assertTrue(db.tasks().prepareStage(id, token, directory, hash))
            exporter.stage(claimed, source, directory) { db.tasks().staged(id, token, directory, it.toString(), hash) == 1 }
            assertEquals(1, db.tasks().publishing(id, token))
            val artifact = requireNotNull(db.fileArtifacts().find(token))
            assertNotNull(DocumentsContract.renameDocument(context.contentResolver, original, exporter.backupName(artifact)))
            // Simulate process death between the two provider renames, then a record replacement/cascade.
            db.tasks().recover()
            when (operation) {
                "delete" -> db.identities().deleteIdentity("fixture")
                "restore" -> {
                    val vault = SecretVault(); val sessions = ApiSessionProvider()
                    val identities = IdentityRepository(db.identities(), vault, globals)
                    val backup = cc.neonteam.e1547.feature.settings.BackupService(context, db, globals, vault, sessions,
                        cc.neonteam.e1547.feature.follows.FollowSync(db, identities), runner)
                    assertTrue(backup.restore(backup.snapshot()))
                    assertEquals(TaskStatus.PAUSED, db.tasks().find(id)?.status)
                    assertNull(db.tasks().find(id)?.workToken)
                    assertNull(globals.settings.first().downloadDirectory)
                }
                else -> db.tasks().dismiss("fixture", id)
            }
            if (operation != "restore") assertNull(db.tasks().find(id))
            assertNotNull(db.fileArtifacts().find(token))
            runner.initialize() // Local recovery works without any network or surviving identity.
            assertArrayEquals(old, context.contentResolver.openInputStream(original)!!.use { it.readBytes() })
            assertEquals(name, find(context, directory, name))
            assertTrue(db.fileArtifacts().all().isEmpty())
            if (operation == "restore") assertEquals("Old cleanup cannot mutate the imported task with a reused numeric ID", TaskStatus.PAUSED, db.tasks().find(id)?.status)
            assertNull(find(context, directory, exporter.temporaryName(artifact)))
            assertNull(find(context, directory, exporter.backupName(artifact)))
            DocumentsContract.deleteDocument(context.contentResolver, original)
        }
    }
    @Test fun publicationAlreadyCompletedIsRecognizedWithoutWritingAnotherCopy(): Unit = runBlocking {
        withFixture { context, db, runner, exporter, directory, source, _ ->
            val bytes = "completed original bytes".toByteArray(); source.writeBytes(bytes)
            val name = "native-completed-${UUID.randomUUID()}.bin"
            val id = db.tasks().insert(task(directory, name)); val claimed = requireNotNull(db.tasks().claimNext(true)); val token = requireNotNull(claimed.workToken)
            assertTrue(db.tasks().prepareStage(id, token, directory, sha(bytes)))
            exporter.stage(claimed, source, directory) { db.tasks().staged(id, token, directory, it.toString(), sha(bytes)) == 1 }
            db.tasks().publishing(id, token)
            val published = exporter.publish(requireNotNull(db.tasks().find(id)))
            // The OS committed, but the process did not persist completion.
            runner.initialize()
            assertEquals(TaskStatus.COMPLETED, db.tasks().find(id)?.status)
            assertEquals(published.uri.toString(), db.tasks().find(id)?.outputUri)
            assertArrayEquals(bytes, context.contentResolver.openInputStream(published.uri)!!.use { it.readBytes() })
            assertTrue(db.fileArtifacts().all().isEmpty())
            DocumentsContract.deleteDocument(context.contentResolver, published.uri)
        }
    }
    @Test fun journalBeforeCreateCleansAnUnpublishedDocumentAfterRecordReplacement(): Unit = runBlocking {
        withFixture { context, db, runner, exporter, directory, _, _ ->
            val name = "native-stage-${UUID.randomUUID()}.bin"
            val id = db.tasks().insert(task(directory, name)); val claimed = requireNotNull(db.tasks().claimNext(true)); val token = requireNotNull(claimed.workToken)
            assertTrue(db.tasks().prepareStage(id, token, directory, sha(byteArrayOf(1, 2, 3))))
            val artifact = requireNotNull(db.fileArtifacts().find(token))
            val temporary = requireNotNull(DocumentsContract.createDocument(context.contentResolver, Uri.parse(directory), "application/octet-stream", exporter.temporaryName(artifact)))
            context.contentResolver.openOutputStream(temporary, "wt")!!.use { it.write(1) }
            // The provider created the document, but the callback never recorded its URI.
            assertNull(db.tasks().find(id)?.temporaryUri)
            db.identities().deleteIdentity("fixture")
            runner.initialize()
            assertTrue(db.fileArtifacts().all().isEmpty())
            assertNull(find(context, directory, exporter.temporaryName(artifact)))
            assertNull(find(context, directory, name))
        }
    }
    private fun task(directory: String, name: String) = TaskRecord(id = 910_000_001, identityId = "fixture", ownerHost = "https://example.invalid", ownerUsername = "",
        action = TaskAction.DOWNLOAD, postId = 1, createdAt = System.currentTimeMillis(), batchId = "recovery", fileName = name, directoryUri = directory)
    private suspend fun withFixture(block: suspend (Context, AppDatabase, TaskRunner, MediaExporter, String, File, GlobalPreferences) -> Unit) {
        val context = ApplicationProvider.getApplicationContext<Context>(); val directory = requireNotNull(GlobalPreferences(context).settings.first().downloadDirectory)
        val prefix = "artifact-${UUID.randomUUID()}"; val preferences = File(context.cacheDir, "$prefix.preferences_pb"); val source = File(context.cacheDir, "$prefix.bin")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { preferences }))
        val db = AppDatabase.open(context, "$prefix.db"); val vault = SecretVault(); val sessions = ApiSessionProvider(); val exporter = MediaExporter(context)
        try {
            assertTrue(exporter.hasGrant(directory))
            db.identities().create(IdentityRecord("fixture", "https://example.invalid", encryptedSecrets = vault.seal("fixture", IdentitySecrets())), AccountPreferences("fixture"))
            val runner = TaskRunner(db, IdentityRepository(db.identities(), vault, globals), globals, DownloadService(context), exporter, PostWriteLocks(), sessions, PostsRepository())
            block(context, db, runner, exporter, directory, source, globals)
        } finally {
            scope.cancel(); scope.coroutineContext.job.join(); db.close(); context.deleteDatabase("$prefix.db"); preferences.delete(); source.delete(); sessions.invalidate()
        }
    }
    private fun sha(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
    private fun find(context: Context, directory: String, name: String): String? {
        val parent = Uri.parse(directory); val children = DocumentsContract.buildChildDocumentsUriUsingTree(parent, DocumentsContract.getDocumentId(parent))
        return context.contentResolver.query(children, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)?.use { cursor ->
            var result: String? = null
            while (cursor.moveToNext()) if (cursor.getString(0) == name) result = name
            result
        }
    }
}
