package cc.neonteam.e1547.posts

import cc.neonteam.e1547.feature.posts.*
import e1547.api.ApiPost
import e1547.api.ApiPostSummary
import org.junit.Assert.*
import org.junit.Test

class RelatedPostsTest {
    private fun post(id: Long, vararg tags: String) = ApiPost(id, null, null, emptyList(), tags = mapOf("general" to tags.toList()))
    private fun summary(id: Long, tags: List<String>, rating: String = "s") = ApiPostSummary(id, null, null, null, 10, 10, "png", 1,
        tags, rating, 1, "uploader", "", 0, 0, false, 0, false, emptyList())

    @Test fun childGalleryQueriesTheParentInIdOrder() {
        assertEquals("parent:7 order:id", RelatedGallery.children(7))
        assertNull(RelatedGallery.orderedIds(RelatedGallery.children(7)))
    }

    @Test fun idGalleryKeepsTheGivenOrder() {
        val query = RelatedGallery.ids(listOf(3, 1, 2))
        assertEquals("id:3,1,2", query)
        assertEquals(listOf(3L, 1L, 2L), RelatedGallery.orderedIds(query))
        assertNull("A single id is an ordinary search", RelatedGallery.orderedIds("id:3"))
        assertNull(RelatedGallery.orderedIds("id:3,x"))
        assertNull(RelatedGallery.orderedIds("id:3,1 cat"))
        assertEquals(listOf(3L, 1L, 2L), RelatedGallery.arrange(query, listOf(post(1), post(2), post(3), post(9))).map { it.id })
        assertEquals(listOf(9L, 1L), RelatedGallery.arrange("parent:7 order:id", listOf(post(9), post(1))).map { it.id })
    }

    @Test fun galleryPagingStopsWhereTheReferenceDoes() {
        val children = RelatedGallery.children(7)
        assertFalse(RelatedGallery.hasNext(RelatedGallery.ids(listOf(1, 2)), rawCount = 2, knownChildren = 0))
        assertFalse("Known children fit one page", RelatedGallery.hasNext(children, rawCount = 5, knownChildren = 5))
        assertTrue(RelatedGallery.hasNext(children, rawCount = 320, knownChildren = 400))
        assertTrue(RelatedGallery.hasNext(children, rawCount = 320, knownChildren = 0))
        assertFalse(RelatedGallery.hasNext(children, rawCount = 0, knownChildren = 400))
    }

    @Test fun galleryHidesBlacklistedPostsButKeepsTheOpenedOne() {
        val posts = listOf(post(1, "cat"), post(2, "dog"), post(3, "dog"), post(4, "fox"))
        assertEquals(listOf(1L, 3L, 4L), RelatedGallery.visible(posts, selectedId = 3, rules = listOf("dog")).map { it.id })
        assertEquals(listOf(1L, 2L, 3L, 4L), RelatedGallery.visible(posts, selectedId = 3, rules = emptyList()).map { it.id })
    }

    @Test fun recommendationsApplyTheBlacklistToFlatTagsAndRating() {
        val found = listOf(summary(1, listOf("cat")), summary(2, listOf("dog", "cat")), summary(3, listOf("fox"), rating = "e"), summary(4, listOf("cat", "fox")))
        assertEquals(listOf(1L, 4L), Recommendations.visible(found, listOf("dog", "rating:e")).map { it.id })
        assertEquals(listOf(1L, 2L, 3L), Recommendations.visible(found, listOf("cat fox")).map { it.id })
        assertEquals("Flat tags still count", listOf(2L, 4L), Recommendations.visible(found, listOf("tagcount:1")).map { it.id })
        assertEquals(found, Recommendations.visible(found, emptyList()))
    }

    @Test fun descriptionsFoldAfterFifteenLinesUnlessOnlyFourWouldHide() {
        val line = 20
        assertEquals(15 * line, DescriptionFold.height(30 * line, line, expanded = false))
        assertTrue(DescriptionFold.overflows(30 * line, line))
        assertEquals(30 * line, DescriptionFold.height(30 * line, line, expanded = true))
        assertEquals(19 * line, DescriptionFold.height(19 * line, line, expanded = false))
        assertFalse(DescriptionFold.overflows(19 * line, line))
        assertEquals(15 * line, DescriptionFold.height(19 * line + 1, line, expanded = false))
        assertTrue(DescriptionFold.overflows(19 * line + 1, line))
        assertEquals(3 * line, DescriptionFold.height(3 * line, line, expanded = false))
    }
}
