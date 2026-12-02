package cc.neonteam.e1547.posts

import cc.neonteam.e1547.feature.posts.Favicons
import java.io.File
import org.junit.Assert.*
import org.junit.Test

class FaviconsTest {
    @Test fun aLinkFindsTheFaviconOfItsSiteByHostAliasOrParent() {
        assertEquals("furaffinity.net", Favicons.host("https://www.furaffinity.net/view/1"))
        assertEquals("twitter.com", Favicons.host("https://x.com/artist/status/1"))
        assertEquals("twitter.com", Favicons.host("https://pbs.twimg.com/media/a.png"))
        assertEquals("furaffinity.net", Favicons.host("https://d.furaffinity.net/art/a.png"))
        assertEquals("mastodon.social", Favicons.host("https://pawb.fun/@artist"))
        assertEquals("bilibili.com", Favicons.host("https://www.bilibili.com/opus/1"))
        assertNull(Favicons.host("https://example.org/a"))
    }

    @Test fun onlyOneLevelOfSubdomainFallsBackToItsParent() {
        assertEquals("Exact multi-label hosts win before the parent", "danbooru.donmai.us", Favicons.host("https://danbooru.donmai.us/posts/1"))
        assertEquals("knowyourmeme.com", Favicons.host("https://i.kym-cdn.com/photos/a.jpg"))
        assertEquals("bsky.app", Favicons.host("https://cdn.bsky.social/a"))
        assertNull("Two labels above a known host are not stripped", Favicons.host("https://a.b.furaffinity.net/x"))
        assertNull("A bare unknown two-label host has no parent", Favicons.host("https://unknown.net/x"))
        assertEquals("Case and www are ignored", "e621.net", Favicons.host("HTTPS://WWW.E926.NET/posts/1"))
    }

    @Test fun nonWebSourcesHaveNoHost() {
        assertNull(Favicons.host("source note: not a url"))
        assertNull(Favicons.host(""))
    }

    @Test fun everyTableHostHasABundledAsset() {
        assertEquals(101, Favicons.hosts.size)
        assertEquals(53, Favicons.aliases.size)
        assertTrue(Favicons.hosts.containsAll(Favicons.aliases.values))
        val bundled = File("src/main/assets/${Favicons.DIRECTORY}").list().orEmpty().toSet()
        assertEquals(Favicons.hosts.map { "$it.png" }.toSet(), bundled)
        assertEquals("favicons/twitter.com.png", Favicons.asset("twitter.com"))
    }
}
