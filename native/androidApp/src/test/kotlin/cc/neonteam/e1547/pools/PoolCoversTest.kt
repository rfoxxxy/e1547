package cc.neonteam.e1547.pools

import cc.neonteam.e1547.feature.pools.PoolCover
import cc.neonteam.e1547.feature.pools.PoolCovers
import e1547.api.ApiPool
import e1547.api.ApiPost
import org.junit.Assert.*
import org.junit.Test

class PoolCoversTest {
    private fun pool(id: Long, vararg posts: Long) = ApiPool(id, "pool_$id", "", posts.toList(), posts.size, true, "", null)
    private fun post(id: Long, vararg tags: String, width: Int = 100, height: Int = 200, file: String? = "https://static.invalid/$id.jpg") =
        ApiPost(id, file, file, emptyList(), width = width, height = height, tags = mapOf("general" to tags.toList()))

    @Test fun theCoverIsThePoolsFirstPostFetchedInOneHiddenInclusiveBatch() {
        val pools = listOf(pool(1, 10, 11), pool(2), pool(3, 30), pool(4, 10))
        assertEquals(listOf(10L, 30L), PoolCovers.coverIds(pools))
        assertEquals("id:10,30 status:any", PoolCovers.query(listOf(10, 30)))
        assertEquals(listOf(30L), PoolCovers.coverIds(pools, known = setOf(10L)))
    }

    @Test fun aCoverRespectsTheBlacklist() {
        val posts = mapOf(10L to post(10, "cat"), 30L to post(30, "dog"))
        assertEquals(PoolCover.Image(posts.getValue(10)), PoolCovers.cover(pool(1, 10, 30), posts, listOf("dog")))
        assertEquals("The first post is the cover even when a later one is visible",
            PoolCover.Blocked, PoolCovers.cover(pool(3, 30, 10), posts, listOf("dog")))
        assertEquals("No cover is shown before the blacklist is known", PoolCover.Empty, PoolCovers.cover(pool(1, 10), posts, null))
        assertEquals(PoolCover.Empty, PoolCovers.cover(pool(2), posts, emptyList()))
        assertEquals("A post the server did not return stays empty", PoolCover.Empty, PoolCovers.cover(pool(5, 50), posts, emptyList()))
    }

    @Test fun aStaggeredCoverTakesTheClampedPostRatioOrThePoolsPlaceholderRatio() {
        assertEquals(0.6f, PoolCovers.ratio(pool(1), PoolCover.Image(post(1, width = 100, height = 400))), 0f)
        assertEquals(1.4f, PoolCovers.ratio(pool(1), PoolCover.Image(post(1, width = 400, height = 100))), 0f)
        assertEquals(1.25f, PoolCovers.ratio(pool(1), PoolCover.Image(post(1, width = 500, height = 400))), 0f)
        assertEquals("A post without a file uses the placeholder", 1.1f, PoolCovers.ratio(pool(7), PoolCover.Image(post(1, file = null))), 0f)
        assertEquals(0.8f, PoolCovers.ratio(pool(6), PoolCover.Empty), 0f)
        assertEquals(1.3f, PoolCovers.ratio(pool(-5), PoolCover.Blocked), 0f)
    }

    @Test fun poolColumnsAreHalfThePostColumnsBetweenTwoAndEight() {
        assertEquals(2, PoolCovers.columns(widthDp = 400f, tileSize = 200))
        assertEquals(3, PoolCovers.columns(widthDp = 1000f, tileSize = 200))
        assertEquals(8, PoolCovers.columns(widthDp = 4000f, tileSize = 100))
    }
}
