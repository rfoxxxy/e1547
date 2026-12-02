package cc.neonteam.e1547.blacklist

import cc.neonteam.e1547.feature.blacklist.BlacklistMatcher
import cc.neonteam.e1547.feature.blacklist.BlacklistPost
import org.junit.Assert.assertEquals
import org.junit.Test

class BlacklistMatcherCacheTest {
    private fun post(id: Long, vararg tags: String) = BlacklistPost(id, mapOf("general" to tags.toList()), 0, 0, false, "s", "jpg",
        100, 100, 1, 1, "uploader", emptyList(), false)

    @Test fun aBlacklistTextIsParsedOnceHoweverManyPostsAndCallersAskForIt() {
        // A text no other test uses, so the cache cannot already hold it.
        val text = "cache_probe_${System.nanoTime()} -safe_tag\nwild*_probe # note\nscore:<0"
        val posts = (1L..500L).map { post(it, if (it % 2 == 0L) "cache_probe_x" else "wild_cat_probe") }
        val before = BlacklistMatcher.parses.get()
        val rules = text.lines()
        posts.forEach { BlacklistMatcher.deniers(it, rules) }
        assertEquals("One text is parsed once", 1, BlacklistMatcher.parses.get() - before)
        // A later preferences emission produces a new but equal list; it is still the same text.
        posts.forEach { BlacklistMatcher.denies(it, text.lines()) }
        assertEquals("An equal rule list reuses the parsed rules", 1, BlacklistMatcher.parses.get() - before)
        BlacklistMatcher.denies(posts.first(), (text + "\nanother_probe").lines())
        assertEquals("A changed text is parsed again", 2, BlacklistMatcher.parses.get() - before)
    }

    @Test fun cachedRulesKeepTheirMeaningAcrossPosts() {
        val rules = listOf("cat -dog", "~fox ~wolf", "score:>=10", "bird* # comment", "")
        assertEquals(listOf("cat -dog"), BlacklistMatcher.deniers(post(1, "cat"), rules))
        assertEquals(emptyList<String>(), BlacklistMatcher.deniers(post(2, "cat", "dog"), rules))
        assertEquals(listOf("~fox ~wolf"), BlacklistMatcher.deniers(post(3, "wolf"), rules))
        assertEquals(listOf("bird*"), BlacklistMatcher.deniers(post(4, "birdhouse"), rules))
        assertEquals(listOf("score:>=10"), BlacklistMatcher.deniers(post(5).copy(score = 12), rules))
    }
}
