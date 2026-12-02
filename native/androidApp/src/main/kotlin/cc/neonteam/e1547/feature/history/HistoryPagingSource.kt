package cc.neonteam.e1547.feature.history

import androidx.paging.PagingSource
import androidx.paging.PagingState
import cc.neonteam.e1547.core.storage.HistoryDao
import cc.neonteam.e1547.core.storage.HistorySummary
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

data class HistoryFilter(
    val search: String = "",
    val link: String = "",
    val title: String = "",
    val subtitle: String = "",
    val categories: List<String> = listOf("ITEMS", "SEARCHES"),
    val types: List<String> = listOf("POSTS", "POOLS", "TOPICS", "USERS", "WIKIS"),
    val day: LocalDate? = null,
    val zone: ZoneId = ZoneId.systemDefault(),
) {
    internal val start: Long? get() = day?.atStartOfDay(zone)?.toInstant()?.toEpochMilli()
    internal val end: Long? get() = day?.plusDays(1)?.atStartOfDay(zone)?.toInstant()?.toEpochMilli()
}

data class HistoryPageKey(val visitedAt: Long, val id: Long)

/** Reference infixRegex escapes input before case-insensitive matching; it is not raw regex. */
internal class HistoryMatcher(filter: HistoryFilter) {
    private fun pattern(text: String) = text.takeIf { it.isNotEmpty() }?.let { Regex(Regex.escape(it), RegexOption.IGNORE_CASE) }
    private val search = pattern(filter.search)
    private val link = pattern(filter.link)
    private val title = pattern(filter.title)
    private val subtitle = pattern(filter.subtitle)

    suspend fun matches(row: HistorySummary, fullSubtitle: suspend () -> String?): Boolean {
        if (link != null && !link.containsMatchIn(row.link)) return false
        if (title != null && (row.title == null || !title.containsMatchIn(row.title))) return false
        val searchInHeading = search == null || search.containsMatchIn(row.link) || row.title?.let(search::containsMatchIn) == true
        if (subtitle == null && searchInHeading) return true
        if (!row.hasDescription) return false
        // Keep only one full body at a time, never a page of bodies or a cached list of them.
        val body = fullSubtitle() ?: return false
        return (subtitle == null || subtitle.containsMatchIn(body)) && (searchInHeading || search?.containsMatchIn(body) == true)
    }
}

/** Keyset pages preserve ties and do not skip rows after an earlier entry is removed. */
class HistoryPagingSource(
    private val dao: HistoryDao,
    private val identityId: String,
    private val filter: HistoryFilter,
) : PagingSource<HistoryPageKey, HistorySummary>() {
    override suspend fun load(params: LoadParams<HistoryPageKey>): LoadResult<HistoryPageKey, HistorySummary> = withContext(Dispatchers.Default) {
        try {
            if (filter.categories.isEmpty() || filter.types.isEmpty()) return@withContext LoadResult.Page(emptyList(), null, null)
            val matcher = HistoryMatcher(filter)
            val result = ArrayList<HistorySummary>(params.loadSize)
            var cursor = params.key
            var exhausted = false
            // A sparse match can be anywhere in the stored text or history. Never cap the scan.
            while (result.size < params.loadSize && !exhausted) {
                currentCoroutineContext().ensureActive()
                if (invalid) return@withContext LoadResult.Invalid()
                val candidates = dao.page(identityId, filter.categories, filter.types, filter.start, filter.end,
                    cursor?.visitedAt, cursor?.id, CANDIDATE_PAGE_SIZE)
                if (candidates.isEmpty()) { exhausted = true; break }
                for ((index, row) in candidates.withIndex()) {
                    currentCoroutineContext().ensureActive()
                    cursor = HistoryPageKey(row.visitedAt, row.id)
                    if (matcher.matches(row) { dao.subtitle(identityId, row.id) }) result += row
                    if (result.size == params.loadSize) {
                        exhausted = index == candidates.lastIndex && candidates.size < CANDIDATE_PAGE_SIZE
                        break
                    }
                }
                if (result.size < params.loadSize && candidates.size < CANDIDATE_PAGE_SIZE) exhausted = true
            }
            if (invalid) LoadResult.Invalid() else LoadResult.Page(result, prevKey = null, nextKey = cursor.takeUnless { exhausted })
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            LoadResult.Error(error)
        }
    }

    override fun getRefreshKey(state: PagingState<HistoryPageKey, HistorySummary>): HistoryPageKey? = null

    companion object { const val PAGE_SIZE = 80; private const val CANDIDATE_PAGE_SIZE = 80 }
}
