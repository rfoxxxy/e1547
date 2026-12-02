package cc.neonteam.e1547.posts

import cc.neonteam.e1547.feature.posts.*
import org.junit.Assert.*
import org.junit.Test

class SearchExpressionTest {
    @Test fun structuredEditsKeepGroupedAndQuotedTags() {
        val source = "cat ~( canine feline ) source:\"two words\" score:>=20 # keep this note"
        val parsed = SearchExpression.parse(source)
        assertEquals(source, parsed.toString())
        assertEquals("two words", parsed["source"])
        assertEquals("cat ~( canine feline ) source:\"two words\" score:>=30 # keep this note", parsed.set("score", ">=30").toString())
    }
    @Test fun completionReplacesOnlyTheTokenAtTheCursorAndKeepsOperators() {
        assertEquals(CursorToken(4, 8, "-", "can"), SearchCompletion.token("cat -can rating:s", 7))
        assertEquals("cat -canine rating:s" to 11, SearchCompletion.replace("cat -can rating:s", 7, "canine"))
        assertEquals("cat ~canine " to 12, SearchCompletion.replace("cat ~can", 8, "canine"))
    }
    @Test fun negativeAndOpenNumericRangesMatchReference() {
        assertTrue(cc.neonteam.e1547.feature.blacklist.NumberRange.matches("-10..-2", -5))
        assertTrue(cc.neonteam.e1547.feature.blacklist.NumberRange.matches("=>20", 20))
        assertTrue(cc.neonteam.e1547.feature.blacklist.NumberRange.matches("..-2", -8))
        assertFalse(cc.neonteam.e1547.feature.blacklist.NumberRange.matches("20..10", 15))
    }
}
