package cc.neonteam.e1547.history

import android.content.Context
import androidx.paging.PagingSource
import androidx.paging.AsyncPagingDataDiffer
import androidx.recyclerview.widget.DiffUtil
import androidx.recyclerview.widget.ListUpdateCallback
import androidx.room3.withWriteTransaction
import androidx.test.core.app.ApplicationProvider
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.history.*
import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.collectLatest
import org.junit.Assert.*
import org.junit.Test

class HistoryPagingTest {
    @Test fun repositoryInvalidationRefreshesPagesAfterInsertAndDelete(): Unit = runBlocking {
        withDatabase { db ->
            val differ = AsyncPagingDataDiffer(object : DiffUtil.ItemCallback<HistorySummary>() {
                override fun areItemsTheSame(oldItem: HistorySummary, newItem: HistorySummary) = oldItem.id == newItem.id
                override fun areContentsTheSame(oldItem: HistorySummary, newItem: HistorySummary) = oldItem == newItem
            }, object : ListUpdateCallback {
                override fun onInserted(position: Int, count: Int) {}
                override fun onRemoved(position: Int, count: Int) {}
                override fun onMoved(fromPosition: Int, toPosition: Int) {}
                override fun onChanged(position: Int, count: Int, payload: Any?) {}
            })
            val job = launch(Dispatchers.Main) { HistoryRepository(db).pages("one", HistoryFilter()).collectLatest(differ::submitData) }
            try {
                db.history().insert(record(1, subtitle = "saved"))
                withTimeout(5_000) { while (withContext(Dispatchers.Main) { differ.snapshot().items.map { it.id } } != listOf(1L)) delay(10) }
                db.history().insert(record(2, subtitle = "saved"))
                withTimeout(5_000) { while (withContext(Dispatchers.Main) { differ.snapshot().items.map { it.id } } != listOf(2L, 1L)) delay(10) }
                db.history().delete("one", listOf(1))
                withTimeout(5_000) { while (withContext(Dispatchers.Main) { differ.snapshot().items.map { it.id } } != listOf(2L)) delay(10) }
            } finally { job.cancelAndJoin() }
        }
    }

    @Test fun largeBodiesStayExactWhileSummariesAndDeepUnicodeMatchesStaySmall(): Unit = runBlocking {
        withDatabase { db ->
            val body = "Ж".repeat(1_100_000) + "\nКОНЕЦ [raw].*{text}\n"
            assertTrue(body.toByteArray().size > 2 * 1024 * 1024)
            repeat(3) { db.history().insert(record(it + 1L, subtitle = body)) }
            val summaries = page(HistoryPagingSource(db.history(), "one", HistoryFilter())).data
            assertEquals(3, summaries.size)
            assertTrue(summaries.all { it.hasDescription && it.subtitlePreview == "Ж".repeat(400) })
            val search = HistoryPagingSource(db.history(), "one", HistoryFilter(subtitle = "конец [raw].*{text}"))
            assertEquals(summaries.map { it.id }, page(search).data.map { it.id })
            assertEquals(listOf(3L, 2L, 1L), page(HistoryPagingSource(db.history(), "one", HistoryFilter(search = "КОНЕЦ"))).data.map { it.id })
            assertEquals(body, HistoryRepository(db).description("one", 2)?.subtitle)
            assertNull(HistoryRepository(db).description("two", 2))
            db.history().delete("two", listOf(2))
            assertEquals(body, db.history().description("one", 2)?.subtitle)
        }
    }

    @Test fun keysetPagingPreservesTiesAndSparseMatchesWithoutAnArbitraryScanLimit(): Unit = runBlocking {
        withDatabase { db ->
            db.withWriteTransaction {
                for (id in 1L..241L) db.history().insert(record(id, subtitle = if (id % 17L == 0L || id == 1L) "match" else "skip"))
                db.history().insert(record(1000, owner = "two", subtitle = "match"))
            }
            val source = HistoryPagingSource(db.history(), "one", HistoryFilter())
            val first = page(source, size = 37)
            assertEquals((241L downTo 205L).toList(), first.data.map { it.id })
            // Removing an entry before the cursor must not shift the next page as OFFSET would.
            db.history().delete("one", listOf(241))
            val rest = collect(source, first.nextKey, size = 37)
            assertEquals((204L downTo 1L).toList(), rest.map { it.id })
            val matches = collect(HistoryPagingSource(db.history(), "one", HistoryFilter(subtitle = "MATCH")), size = 3)
            assertEquals((240L downTo 1L).filter { it % 17L == 0L || it == 1L }, matches.map { it.id })
            // Includes the final short candidate batch, even when a page ends partway through it.
            assertEquals((241L downTo 1L).toList(), (first.data + rest).map { it.id })
        }
    }

    @Test fun independentLiteralFiltersRespectNullFieldsCategoriesTypesAndLocalDateBounds(): Unit = runBlocking {
        withDatabase { db ->
            val zone = ZoneId.of("America/New_York")
            val day = LocalDate.of(2026, 3, 8) // A 23-hour local day.
            val start = day.atStartOfDay(zone).toInstant().toEpochMilli()
            val end = day.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()
            val target = record(1, subtitle = "body text", title = "Кошка [draft].*").copy(visitedAt = start, link = "https://one.invalid/posts/42?x={value}")
            db.history().insert(target)
            db.history().insert(target.copy(id = 2, visitedAt = end - 1))
            db.history().insert(target.copy(id = 3, visitedAt = end))
            db.history().insert(target.copy(id = 4, visitedAt = start - 1))
            db.history().insert(target.copy(id = 5, category = "SEARCHES"))
            db.history().insert(target.copy(id = 6, type = "WIKIS"))
            db.history().insert(target.copy(id = 7, title = null))
            db.history().insert(target.copy(id = 8, subtitle = null))
            val filter = HistoryFilter(link = "?x={value}", title = "кошКА [draft].*", subtitle = "BODY", categories = listOf("ITEMS"), types = listOf("POSTS"), day = day, zone = zone)
            assertEquals(listOf(2L, 1L), page(HistoryPagingSource(db.history(), "one", filter)).data.map { it.id })
            assertTrue(page(HistoryPagingSource(db.history(), "one", filter.copy(title = "кош.*"))).data.isEmpty())
            assertTrue(page(HistoryPagingSource(db.history(), "one", filter.copy(categories = emptyList()))).data.isEmpty())
            assertTrue(page(HistoryPagingSource(db.history(), "two", filter)).data.isEmpty())
        }
    }

    @Test fun duplicateExistsKeepsExactThreeMinuteNullAndOwnerSemantics(): Unit = runBlocking {
        withDatabase { db ->
            val item = record(0, subtitle = "Ж".repeat(1_100_000), title = null).copy(visitedAt = 1_000_000)
            assertTrue(db.history().record(item))
            assertFalse(db.history().record(item.copy(visitedAt = 1_179_999)))
            assertTrue(db.history().record(item.copy(visitedAt = 1_180_000)))
            assertTrue(db.history().record(item.copy(visitedAt = 1_180_001, title = "")))
            assertTrue(db.history().record(item.copy(identityId = "two", visitedAt = 1_180_001)))
            assertTrue(db.history().record(item.copy(visitedAt = 1_180_002, thumbnails = "[\"second\",\"first\"]")))
            db.history().clear("two")
            assertEquals(4, page(HistoryPagingSource(db.history(), "one", HistoryFilter())).data.size)
        }
    }

    private suspend fun withDatabase(block: suspend (AppDatabase) -> Unit) {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val name = "history-${UUID.randomUUID()}.db"
        val db = AppDatabase.open(context, name)
        try {
            for (owner in listOf("one", "two")) db.identities().create(
                IdentityRecord(owner, "https://$owner.invalid", encryptedSecrets = byteArrayOf(1)), AccountPreferences(owner))
            block(db)
        } finally { db.close(); context.deleteDatabase(name) }
    }

    private fun record(id: Long, owner: String = "one", subtitle: String? = null, title: String? = null) = HistoryRecord(
        id, owner, 1_000, "https://one.invalid/posts/$id", title, subtitle, "ITEMS", "POSTS", "[]")

    private suspend fun page(source: HistoryPagingSource, key: HistoryPageKey? = null, size: Int = 80): PagingSource.LoadResult.Page<HistoryPageKey, HistorySummary> {
        val result = source.load(if (key == null) PagingSource.LoadParams.Refresh(null, size, false) else PagingSource.LoadParams.Append(key, size, false))
        return result as PagingSource.LoadResult.Page<HistoryPageKey, HistorySummary>
    }

    private suspend fun collect(source: HistoryPagingSource, start: HistoryPageKey? = null, size: Int): List<HistorySummary> {
        val result = mutableListOf<HistorySummary>()
        var cursor = start
        do {
            val next = page(source, cursor, size)
            result += next.data
            cursor = next.nextKey
        } while (cursor != null)
        return result
    }
}
