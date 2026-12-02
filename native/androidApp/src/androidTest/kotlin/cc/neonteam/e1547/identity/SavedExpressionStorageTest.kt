package cc.neonteam.e1547.identity

import android.content.Context
import androidx.sqlite.driver.bundled.BundledSQLiteDriver
import androidx.sqlite.execSQL
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import cc.neonteam.e1547.core.storage.*
import java.util.UUID
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class SavedExpressionStorageTest {
    @Test fun versionOneMigratesWithoutLosingAccountsAndSavedExpressionsRemainIsolated(): Unit = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val name = "migration-${UUID.randomUUID()}.db"
        val path = context.getDatabasePath(name)
        path.parentFile?.mkdirs()
        val schema = JSONObject(InstrumentationRegistry.getInstrumentation().context.assets
            .open("cc.neonteam.e1547.core.storage.AppDatabase/1.json").bufferedReader().use { it.readText() }).getJSONObject("database")
        BundledSQLiteDriver().open(path.absolutePath).use { connection ->
            val entities = schema.getJSONArray("entities")
            for (index in 0 until entities.length()) {
                val entity = entities.getJSONObject(index)
                val table = entity.getString("tableName")
                connection.execSQL(entity.getString("createSql").replace("\${TABLE_NAME}", table))
                val indices = entity.optJSONArray("indices") ?: org.json.JSONArray()
                for (i in 0 until indices.length()) connection.execSQL(indices.getJSONObject(i).getString("createSql").replace("\${TABLE_NAME}", table))
            }
            connection.execSQL("INSERT INTO identities VALUES ('one','https://e926.net','reader',X'0102',7)")
            connection.execSQL("INSERT INTO account_preferences VALUES ('one','cat score:20','user:42',60,3)")
            connection.execSQL("PRAGMA user_version = 1")
        }
        var database = AppDatabase.open(context, name)
        try {
            val account = requireNotNull(database.identities().identity("one"))
            assertEquals(7L, account.revision); assertArrayEquals(byteArrayOf(1, 2), account.encryptedSecrets)
            assertEquals("cat score:20", database.identities().preferences("one")?.homeTags)
            assertFalse(requireNotNull(database.identities().preferences("one")).blacklistLocal)
            database.identities().updatePreferences(requireNotNull(database.identities().preferences("one")).copy(blacklistLocal = true))
            database.identities().saveProfile(AccountProfile("one", 42, "reader", null, false, 20, "Member"), "server_rule", 80, 7)
            assertEquals("user:42", database.identities().preferences("one")?.blacklist)
            database.identities().create(IdentityRecord("two", "https://e926.net", "other", byteArrayOf(3)), AccountPreferences("two"))
            val saved = database.savedExpressions()
            saved.toggle("one", "cat", SavedExpressionType.UPDATE)
            val first = requireNotNull(saved.find("one", "cat"))
            saved.save(first.copy(latest = 42, unseen = 8))
            saved.toggle("one", "cat", SavedExpressionType.NOTIFY)
            saved.toggle("two", "cat", SavedExpressionType.BOOKMARK)
            assertEquals(first.id, saved.find("one", "cat")?.id)
            assertEquals(8, saved.find("one", "cat")?.unseen)
            assertEquals(SavedExpressionType.NOTIFY, saved.find("one", "cat")?.type)
            saved.toggle("one", "cat", SavedExpressionType.NOTIFY)
            assertEquals(SavedExpressionType.UPDATE, saved.find("one", "cat")?.type)
            saved.toggle("one", "cat", SavedExpressionType.NOTIFY)
            database.close(); database = AppDatabase.open(context, name)
            assertEquals(42L, database.savedExpressions().find("one", "cat")?.latest)
            assertTrue(requireNotNull(database.identities().preferences("one")).blacklistLocal)
            database.identities().deleteIdentity("one")
            assertTrue(database.savedExpressions().observe("one").first().isEmpty())
            assertEquals(SavedExpressionType.BOOKMARK, database.savedExpressions().find("two", "cat")?.type)
            database.savedExpressions().toggle("two", "cat", SavedExpressionType.BOOKMARK)
            assertNull(database.savedExpressions().find("two", "cat"))
            database.savedExpressions().toggle("two", "Wolf", SavedExpressionType.UPDATE)
            database.savedExpressions().toggle("two", "wolf", SavedExpressionType.NOTIFY)
            assertEquals(listOf("Wolf" to SavedExpressionType.NOTIFY), database.savedExpressions().all("two").map { it.expression to it.type })
            database.savedExpressions().toggle("two", "WOLF", SavedExpressionType.UPDATE)
            assertTrue(database.savedExpressions().all("two").isEmpty())
        } finally { database.close(); context.deleteDatabase(name) }
    }
}
