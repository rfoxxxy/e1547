package cc.neonteam.e1547.follows

import androidx.sqlite.execSQL
import androidx.room3.withWriteTransaction
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.follows.*
import e1547.api.ApiPost
import java.util.UUID
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class FollowPersistenceTest {
    @Test fun versionTwoKeepsExistingFollowDataAndHistoryRetentionUsesBothBounds(): Unit = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val name = "follow-migration-${UUID.randomUUID()}.db"
        val path = context.getDatabasePath(name); path.parentFile?.mkdirs()
        val schema = org.json.JSONObject(androidx.test.platform.app.InstrumentationRegistry.getInstrumentation().context.assets
            .open("cc.neonteam.e1547.core.storage.AppDatabase/2.json").bufferedReader().use { it.readText() }).getJSONObject("database")
        androidx.sqlite.driver.bundled.BundledSQLiteDriver().open(path.absolutePath).use { connection ->
            val entities = schema.getJSONArray("entities")
            for (index in 0 until entities.length()) {
                val entity = entities.getJSONObject(index); val table = entity.getString("tableName")
                connection.execSQL(entity.getString("createSql").replace("\${TABLE_NAME}", table))
                val indices = entity.optJSONArray("indices") ?: org.json.JSONArray()
                for (i in 0 until indices.length()) connection.execSQL(indices.getJSONObject(i).getString("createSql").replace("\${TABLE_NAME}", table))
            }
            connection.execSQL("INSERT INTO identities VALUES ('one','https://e926.net','reader',X'0102',7)")
            connection.execSQL("INSERT INTO account_preferences VALUES ('one','cat','gore',60,3,1)")
            connection.execSQL("INSERT INTO saved_expressions VALUES (4,'one','cat','NOTIFY','Cats','kitty',100,7,'preview',500)")
            connection.execSQL("PRAGMA user_version = 2")
        }
        val db = AppDatabase.open(context, name)
        try {
            val follow = requireNotNull(db.savedExpressions().find("one", "cat"))
            assertEquals(4L, follow.id); assertEquals(7, follow.unseen); assertEquals("kitty", follow.alias); assertEquals(100L, follow.latest)
            assertTrue(requireNotNull(db.identities().preferences("one")).writeHistory)
            assertFalse(requireNotNull(db.identities().preferences("one")).trimHistory)
            db.identities().create(IdentityRecord("two", "https://two.invalid", encryptedSecrets = byteArrayOf(2)), AccountPreferences("two"))
            db.withWriteTransaction {
                for (i in 0..5002) db.history().insert(HistoryRecord(identityId = "one", visitedAt = 1_000_000L + i, link = "/posts/$i", title = null, subtitle = null, category = "ITEMS", type = "POSTS", thumbnails = "[]"))
                db.history().insert(HistoryRecord(identityId = "two", visitedAt = 1, link = "/posts/1", title = null, subtitle = null, category = "ITEMS", type = "POSTS", thumbnails = "[]"))
            }
            db.history().trim("one", 0)
            assertEquals(5000, db.history().observe("one").first().size)
            assertEquals(1_000_003L, db.history().observe("one").first().last().visitedAt)
            db.history().trim("one", 1_004_999)
            assertEquals(3, db.history().observe("one").first().size)
            assertEquals(1, db.history().observe("two").first().size)
        } finally { db.close(); context.deleteDatabase(name) }
    }

    @Test fun attemptedEventSurvivesANewerDeltaAndReadCancelsAllAttemptSnapshots(): Unit = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val name = "attempt-${UUID.randomUUID()}.db"
        var db = AppDatabase.open(context, name)
        try {
            db.identities().create(IdentityRecord("one", "https://one.invalid", "reader", byteArrayOf(1)), AccountPreferences("one"))
            db.savedExpressions().save(SavedExpressionRecord(identityId = "one", expression = "cat", type = SavedExpressionType.NOTIFY, latest = 10))
            val original = requireNotNull(db.savedExpressions().find("one", "cat"))
            db.savedExpressions().commit(original, original.copy(latest = 12, unseen = 2))
            val attempted = db.followNotifications().pending().single()
            assertEquals(1, db.followNotifications().attempt(attempted.followId, attempted.token))
            val after = requireNotNull(db.savedExpressions().find("one", "cat"))
            db.savedExpressions().commit(after, after.copy(latest = 13, unseen = 3))
            db.close(); db = AppDatabase.open(context, name)
            val events = db.followNotifications().pending()
            assertEquals(2, events.size)
            assertEquals(listOf(2, 1), events.map { it.delta })
            assertTrue(events[0].attempted); assertFalse(events[1].attempted)
            assertEquals(listOf(12L, 13L), events.map { it.latest })
            db.followNotifications().acknowledge(events[0].followId, events[0].token)
            assertEquals(events[1].token, db.followNotifications().pending().single().token)
            db.followNotifications().attempt(events[1].followId, events[1].token)
            FollowRepository(db).read("one", "cat")
            val read = db.followNotifications().pending().single()
            assertEquals(0, read.unseen)
            val seen = requireNotNull(db.savedExpressions().find("one", "cat"))
            db.savedExpressions().commit(seen, seen.copy(latest = 14, unseen = 1))
            assertEquals(1, db.followNotifications().pending().size)
            assertEquals(14L, db.followNotifications().pending().single().latest)
        } finally { db.close(); context.deleteDatabase(name) }
    }

    @Test fun watermarksOutboxEditsAndHistoryStayIsolatedAcrossReopen(): Unit = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val name = "follow-${UUID.randomUUID()}.db"
        var db = AppDatabase.open(context, name)
        try {
            for (id in listOf("one", "two")) db.identities().create(IdentityRecord(id, "https://$id.invalid", encryptedSecrets = byteArrayOf(1)), AccountPreferences(id))
            var dao = db.savedExpressions()
            for (id in listOf("one", "two")) dao.save(SavedExpressionRecord(identityId = id, expression = "cat", type = SavedExpressionType.NOTIFY, latest = 10, updatedAt = 99))
            val original = requireNotNull(dao.find("one", "cat"))
            assertTrue(dao.commit(original, FollowRules.merge(original, listOf(ApiPost(11, null, null, emptyList())), 100)))
            assertEquals(1, db.followNotifications().pending().single().delta)
            db.close(); db = AppDatabase.open(context, name); dao = db.savedExpressions()
            val afterRestart = requireNotNull(dao.find("one", "cat"))
            assertEquals(11L, afterRestart.latest); assertEquals(1, afterRestart.unseen)
            assertEquals(1, db.followNotifications().pending().single().delta)
            assertEquals(0, dao.find("two", "cat")?.unseen)
            val next = FollowRules.merge(afterRestart, listOf(ApiPost(12, null, null, emptyList())), 200)
            assertTrue(dao.commit(afterRestart, next)); assertEquals(2, db.followNotifications().pending().single().delta)
            assertFalse("An older response cannot overwrite a visit", dao.commit(afterRestart, afterRestart.copy(unseen = 9)))
            FollowRepository(db).visit("one", "cat", listOf(ApiPost(2, null, null, emptyList())))
            assertEquals(12L, dao.find("one", "cat")?.latest); assertEquals(0, dao.find("one", "cat")?.unseen)
            assertEquals(0, db.followNotifications().pending().single().unseen)
            dao.force("one"); assertNull(dao.find("one", "cat")?.updatedAt); assertEquals(99L, dao.find("two", "cat")?.updatedAt)
            val item = HistoryRecord(identityId = "one", visitedAt = 1_000_000, link = "/posts/1", title = null, subtitle = null, category = "ITEMS", type = "POSTS", thumbnails = "[\"a\",\"b\"]")
            assertTrue(db.history().record(item)); assertFalse(db.history().record(item.copy(visitedAt = 1_100_000)))
            assertTrue(db.history().record(item.copy(identityId = "two", visitedAt = 1_100_000)))
            assertTrue(db.history().record(item.copy(visitedAt = 1_100_000, thumbnails = "[\"b\",\"a\"]")))
            assertEquals(1_000_000L, db.history().observe("one").first().last().visitedAt)
            db.history().trim("one", 1_050_000)
            assertEquals(1, db.history().observe("one").first().size); assertEquals(1, db.history().observe("two").first().size)
            db.identities().deleteIdentity("one")
            assertTrue(db.history().observe("one").first().isEmpty()); assertTrue(dao.all("one").isEmpty())
            assertTrue(db.followNotifications().pending().isEmpty()); assertEquals(1, dao.all("two").size)
        } finally { db.close(); context.deleteDatabase(name) }
    }
}
