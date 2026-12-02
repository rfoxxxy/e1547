package cc.neonteam.e1547.follows

import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.follows.FollowRules
import e1547.api.ApiPost
import org.junit.Assert.*
import org.junit.Test

class FollowRulesTest {
    private fun follow(expression: String = "cat") = SavedExpressionRecord(id = 1, identityId = "one", expression = expression, type = SavedExpressionType.NOTIFY)
    private fun post(id: Long, preview: String? = null) = ApiPost(id, preview, null, emptyList(), tags = mapOf("general" to listOf("cat", "blue_fox", "a.b")))
    @Test fun expressionLookupIgnoresCaseAndPrefersTheExactRow() {
        val rows = listOf(follow("Wolf"), follow("cat").copy(id = 2), follow("CAT").copy(id = 3))
        assertEquals(1L, rows.byExpression("wolf")?.id); assertEquals(1L, rows.byExpression("WOLF")?.id)
        assertEquals(3L, rows.byExpression("CAT")?.id); assertEquals(2L, rows.byExpression("Cat")?.id)
        assertNull(rows.byExpression("wol")); assertNull(rows.byExpression("wolf_"))
    }
    @Test fun firstNonemptyBaselineAndLaterUniqueIdsKeepMonotonicWatermark() {
        val baseline = FollowRules.merge(follow(), listOf(post(10), post(9, "preview")), 1_000)
        assertEquals(10L, baseline.latest); assertEquals(0, baseline.unseen); assertEquals("preview", baseline.thumbnail)
        val update = FollowRules.merge(baseline, (10L..17L).map(::post) + post(17), 700_000)
        assertEquals(7, update.unseen); assertEquals(17L, update.latest)
        val empty = FollowRules.merge(update, emptyList(), 1_400_000)
        assertEquals(update.latest, empty.latest); assertEquals(7, empty.unseen); assertEquals("preview", empty.thumbnail)
        val staleVisit = FollowRules.merge(empty, listOf(post(3, "older")), 1_400_100, visited = true)
        assertEquals(17L, staleVisit.latest); assertEquals(0, staleVisit.unseen); assertEquals("preview", staleVisit.thumbnail)
    }
    @Test fun wildcardCaseAndBalancedTimelineMatchReference() {
        assertTrue(FollowRules.matches(post(1), "BLUE_*")); assertTrue(FollowRules.matches(post(1), "CAT"))
        assertFalse(FollowRules.matches(post(1), "a?b")); assertTrue(FollowRules.matches(post(1), "a.b"))
        val rows = (1..41).map { follow("tag$it") } + follow("two tags") + follow("pool:3") + follow("bookmark").copy(type = SavedExpressionType.BOOKMARK)
        val groups = FollowRules.timelineGroups(rows)
        assertEquals(listOf(21, 20), groups.map { it.size }); assertEquals("tag22", groups[1].first())
    }
    @Test fun exactRefreshBoundariesAndRawEligibilityPrecedeVisibility() {
        val row = follow().copy(updatedAt = 1_000, latest = 10)
        assertFalse(FollowRules.due(row, 3_601_000)); assertTrue(FollowRules.due(row, 3_601_001))
        assertFalse(FollowRules.due(row.copy(type = SavedExpressionType.BOOKMARK), Long.MAX_VALUE))
        assertTrue(FollowRules.due(follow().copy(type = SavedExpressionType.BOOKMARK), 0))
        assertFalse(FollowRules.complete(row, listOf(post(11)), 200, 200))
        assertTrue(FollowRules.complete(row, listOf(post(10)), 200, 200))
        assertTrue(FollowRules.complete(row, emptyList(), 199, 200))
        assertEquals(1_000L, FollowRules.merge(row, emptyList(), 601_000).updatedAt)
        assertEquals(601_001L, FollowRules.merge(row, emptyList(), 601_001).updatedAt)
    }
}
