package cc.neonteam.e1547.identity

import android.content.Context
import androidx.room3.withWriteTransaction
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import cc.neonteam.e1547.core.identity.IdentitySecrets
import cc.neonteam.e1547.core.identity.SecretVault
import cc.neonteam.e1547.core.storage.*
import java.util.UUID
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class IdentityStorageTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val name = "identity-test-${UUID.randomUUID()}.db"
    private var db: AppDatabase? = null
    private fun open() = AppDatabase.open(context, name).also { db = it }
    @After fun cleanup() { db?.close(); context.deleteDatabase(name) }

    @Test fun twoSameHostAccountsAndCustomHostStayIsolatedAndDeletionCascades() = runBlocking {
        val database = open()
        val dao = database.identities()
        val vault = SecretVault()
        listOf("first", "second", "custom").forEach { id ->
            dao.create(IdentityRecord(id, if (id == "custom") "https://custom.invalid" else "https://e926.net", id,
                vault.seal(id, IdentitySecrets(apiKey = "key-$id", cookie = "cf_clearance=$id"))), AccountPreferences(id, homeTags = id))
            dao.upsertProfile(AccountProfile(id, 1, id, null, false, 20, "Member"))
        }
        assertEquals(3, dao.summaries().size)
        assertEquals("key-first", vault.open("first", requireNotNull(dao.identity("first")).encryptedSecrets).apiKey)
        assertTrue(runCatching { vault.open("second", requireNotNull(dao.identity("first")).encryptedSecrets) }.isFailure)
        dao.deleteIdentity("first")
        assertNull(dao.preferences("first"))
        assertNull(dao.observeProfile("first").first())
        assertEquals("second", dao.preferences("second")?.homeTags)
        assertEquals("cf_clearance=custom", vault.open("custom", requireNotNull(dao.identity("custom")).encryptedSecrets).cookie)
    }

    @Test fun lateProfileFromOldRevisionCannotOverwriteAnEditedIdentity() = runBlocking {
        val dao = open().identities()
        val old = IdentityRecord("account", "https://e926.net", "old", byteArrayOf(1), revision = 0)
        dao.create(old, AccountPreferences("account", blacklist = "old_rule"))
        val edited = old.copy(username = "new", revision = 1)
        val newProfile = AccountProfile("account", 22, "new", null, false, 20, "Member")
        dao.saveEdited(edited, AccountPreferences("account", blacklist = "new_rule"), newProfile, true)
        dao.saveProfile(AccountProfile("account", 11, "old", null, false, 20, "Member"), "old_rule", 100, expectedRevision = 0)
        assertEquals("new", dao.identity("account")?.username)
        assertEquals("new_rule", dao.preferences("account")?.blacklist)
        assertEquals(22L, dao.observeProfile("account").first()?.remoteId)
    }

    @Test fun bundledDriverPreservesOversizedPreferenceColumnsAndTransactionRollbackAfterReopen() = runBlocking {
        var database = open()
        val home = "🦊漢字".repeat(300_000)
        val blacklist = "é".repeat(1_200_000)
        assertTrue(home.toByteArray().size > 2 * 1024 * 1024)
        assertTrue(blacklist.toByteArray().size > 2 * 1024 * 1024)
        database.identities().create(IdentityRecord("large", "https://e926.net", encryptedSecrets = byteArrayOf(1)),
            AccountPreferences("large", homeTags = home, blacklist = blacklist))
        try {
            database.withWriteTransaction {
                database.identities().deleteIdentity("large")
                error("rollback")
            }
        } catch (_: IllegalStateException) { }
        database.close()
        database = open()
        assertEquals(home, database.identities().preferences("large")?.homeTags)
        assertEquals(blacklist, database.identities().preferences("large")?.blacklist)
        assertEquals(1, database.identities().summaries().size)
    }
}
