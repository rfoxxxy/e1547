package cc.neonteam.e1547.community

import cc.neonteam.e1547.feature.community.*
import org.junit.Assert.*
import org.junit.Test

class CommunityBehaviorTest {
    @Test fun quoteRemovesOnlyTheFirstAttributedQuoteAndKeepsRemainingContent() {
        val body = "[quote]\"prior\":/users/1 said:\nold[/quote]\nanswer\n[quote]unattributed[/quote]"
        assertEquals("[quote]\"reader\":/users/42 said:\nanswer\n[quote]unattributed[/quote][/quote]\n", attributedQuote("reader", 42, body))
    }
    @Test fun filtersKeepReferenceWireNamesAndNullableTriState() {
        val topics = ConversationFilters(text = "native", order = "id_asc", category = 11, sticky = false, locked = true)
            .query(ConversationKind.TOPICS, null)
        assertEquals(mapOf("search[title_matches]" to "native", "search[order]" to "id_asc", "search[category_id]" to "11",
            "search[is_sticky]" to "false", "search[is_locked]" to "true"), topics)
        assertTrue(ConversationFilters().query(ConversationKind.COMMENTS, null).isEmpty())
        assertEquals("comment", ConversationFilters(groupComments = false).query(ConversationKind.COMMENTS, 1000)["group_by"])
        assertEquals("1000", ConversationFilters(order = "id_asc").query(ConversationKind.COMMENTS, 1000)["search[post_id]"])
    }
    @Test fun authorBlockIsAnExactRuleAndDoesNotChangePostBlacklistSyntax() {
        assertTrue(blockedAuthor("cat\nuser:42\ngore", 42))
        assertFalse(blockedAuthor("user:420\nuser:!42\n-user:42\n# user:42", 42))
    }
    @Test fun incomingCommunityQueriesKeepTheirFiltersAndPostCommentsDefaultToIndividualOldest() {
        val postComments = conversationFilters(ConversationKind.COMMENTS, 1000, emptyMap()).query(ConversationKind.COMMENTS, 1000)
        assertEquals("comment", postComments["group_by"])
        assertEquals("id_asc", postComments["search[order]"])
        val query = mapOf("search[title_matches]" to "android", "search[category_id]" to "11", "search[is_locked]" to "false", "search[order]" to "id_desc")
        assertEquals(query, conversationFilters(ConversationKind.TOPICS, null, query).query(ConversationKind.TOPICS, null))
    }
    @Test fun reportsAndDeletionFlagsHaveDistinctRequiredFields() {
        assertFalse(ReportState(ready = true, reason = "Reason").valid(ReportTarget("post", 42)))
        assertTrue(ReportState(ready = true, reason = "Reason", category = 6).valid(ReportTarget("post", 42)))
        assertTrue(ReportState(ready = true, reason = "Reason").valid(ReportTarget("comment", 42)))
        assertFalse(ReportState(ready = true, flag = "inferior", parent = "42").valid(ReportTarget("post", 42, true)))
        assertTrue(ReportState(ready = true, flag = "inferior", parent = "43").valid(ReportTarget("post", 42, true)))
    }
}
