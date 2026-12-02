package cc.neonteam.e1547.history

import cc.neonteam.e1547.core.storage.HistorySummary
import cc.neonteam.e1547.feature.history.HistoryFilter
import cc.neonteam.e1547.feature.history.HistoryMatcher
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class HistoryMatcherTest {
    private val row = HistorySummary(1, 1, "https://example.invalid/posts/1", "Title", "Preview", true, "ITEMS", "POSTS", "[]")

    @Test fun unfilteredAndHeadingOnlySearchesNeverReadTheFullBody(): Unit = runBlocking {
        val noBody: suspend () -> String? = { error("A summary-only search must not load a body") }
        assertTrue(HistoryMatcher(HistoryFilter()).matches(row, noBody))
        assertTrue(HistoryMatcher(HistoryFilter(link = "POSTS", title = "title")).matches(row, noBody))
        assertTrue(HistoryMatcher(HistoryFilter(search = "title")).matches(row, noBody))
        assertFalse(HistoryMatcher(HistoryFilter(title = "missing")).matches(row, noBody))
    }

    @Test fun bothBodyFiltersReadOneExactBodyAndMatchBeyondPreview(): Unit = runBlocking {
        var reads = 0
        val body = "x".repeat(10_000) + "ΚΌΣΜΟΣ\nliteral [text].*{value}"
        assertTrue(HistoryMatcher(HistoryFilter(search = "κόσμος", subtitle = "[text].*{value}")).matches(row) { reads++; body })
        assertEquals(1, reads)
        assertFalse(HistoryMatcher(HistoryFilter(subtitle = "[other].*")).matches(row) { body })
    }
}
