package cc.neonteam.e1547.probe

import android.content.Context
import androidx.room3.withWriteTransaction
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.util.UUID

@RunWith(AndroidJUnit4::class)
class StorageProbeTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val databaseName = "storage-probe-${UUID.randomUUID()}.db"
    private var database: ProbeDatabase? = null

    @After
    fun cleanUp() {
        database?.close()
        context.deleteDatabase(databaseName)
    }

    @Test
    fun bundledDriverPreservesMultipleOversizedUnicodeColumnsAfterReopen() = runBlocking {
        // Both columns exceed CursorWindow's historical 2 MiB row boundary.
        // This DAO round-trip catches accidental reintroduction of that read path.
        val record = ProbeText(1, "🦊漢字".repeat(300_000), "é".repeat(1_200_000))
        assertTrue(record.body.toByteArray(Charsets.UTF_8).size > 2 * 1024 * 1024)
        assertTrue(record.notes.toByteArray(Charsets.UTF_8).size > 2 * 1024 * 1024)
        val first = ProbeDatabase.open(context, databaseName).also { database = it }
        first.text().insert(listOf(record))
        assertEquals(record, first.text().get(1))
        first.close()

        val reopened = ProbeDatabase.open(context, databaseName).also { database = it }
        assertEquals(record, reopened.text().get(1))
    }

    @Test
    fun transactionsRollbackAndLongListsUseLightweightPages() = runBlocking {
        val db = ProbeDatabase.open(context, databaseName).also { database = it }
        db.withWriteTransaction {
            db.text().insert((1L..2_000L).map { ProbeText(it, "body $it", "notes $it") })
        }
        assertEquals(2_000, db.text().count())
        assertEquals((981L..1_020L).toList(), db.text().ids(limit = 40, offset = 980))
        try {
            db.withWriteTransaction {
                db.text().insert(listOf(ProbeText(2_001, "rolled back", "")))
                error("abort transaction")
            }
        } catch (_: IllegalStateException) {
            // Read outside the failed transaction to verify actual rollback.
        }
        assertNull(db.text().get(2_001))
        assertEquals(2_000, db.text().count())
    }
}
