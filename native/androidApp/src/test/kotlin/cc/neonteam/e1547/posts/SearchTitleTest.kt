package cc.neonteam.e1547.posts

import cc.neonteam.e1547.feature.posts.SearchTitle
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SearchTitleTest {
    @Test fun aSearchForOneUploaderIsTitledAsTheirUploads() {
        assertEquals(SearchTitle.Uploads(null), SearchTitle.of("user:me", username = "me"))
        assertEquals("The signed-in name matches regardless of case", SearchTitle.Uploads(null), SearchTitle.of("user:Me", username = "me"))
        assertEquals(SearchTitle.Uploads("some_artist"), SearchTitle.of("user:some_artist", username = "me"))
        assertEquals(SearchTitle.Uploads("some_artist"), SearchTitle.of("  user:some_artist ", username = ""))
    }

    @Test fun anyTopLevelUserTermTitlesTheSearchAsInTheReference() {
        assertEquals(SearchTitle.Uploads(null), SearchTitle.of("user:me cat", username = "me"))
        assertEquals(SearchTitle.Uploads("foo"), SearchTitle.of("rating:s user:foo", username = "me"))
        assertEquals("The first user term names the uploader", SearchTitle.Uploads("foo"), SearchTitle.of("user:foo user:bar", username = "me"))
        assertEquals("An empty user term is no user term", SearchTitle.Uploads("foo"), SearchTitle.of("user: user:foo", username = "me"))
        assertEquals("The reference shows an id lookup's value as the name", SearchTitle.Uploads("!42"), SearchTitle.of("user:!42", username = "me"))
    }

    @Test fun anyOtherSearchKeepsTheSearchTitle() {
        assertNull(SearchTitle.of("", username = "me"))
        assertNull(SearchTitle.of("cat", username = "me"))
        assertNull(SearchTitle.of("-user:me", username = "me"))
        assertNull(SearchTitle.of("~user:me", username = "me"))
        assertNull("A grouped term is not top-level", SearchTitle.of("( user:me ) cat", username = "me"))
        assertNull(SearchTitle.of("user:", username = "me"))
        assertNull(SearchTitle.of("fav:me", username = "me"))
        assertNull("Favorites take precedence in the reference", SearchTitle.of("user:foo fav:me", username = "me"))
        assertNull("Hot takes precedence in the reference", SearchTitle.of("order:rank user:foo", username = "me"))
    }
}
