package cc.neonteam.e1547.posts

import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.feature.tags.TagCategory
import e1547.api.ApiPool
import e1547.api.ApiTag
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class MetatagSuggestionsTest {
    private val tagSearches = mutableListOf<String>()
    private val poolSearches = mutableListOf<String>()
    private val userSearches = mutableListOf<String>()
    private var tags = listOf(ApiTag(1, "webm_tag", 12, 0))
    private val pools = listOf(ApiPool(5, "otter_adventures", "", emptyList(), 3, true, "", null))

    private fun suggest(term: String) = runBlocking {
        MetatagSuggestions.suggest(term, tags = { tagSearches += it; tags }, pools = { poolSearches += it; pools },
            users = { userSearches += it; listOf("fox_artist", "foxtrot") })
    }
    private fun names(term: String) = suggest(term).map { it.name }

    @Test fun aMetatagWithFixedValuesSuggestsThoseThatStartAsTyped() {
        assertEquals(listOf("rating:explicit", "rating:questionable", "rating:safe"), names("rating:"))
        assertEquals(listOf("order:score", "order:score_asc"), names("order:sc"))
        assertEquals(listOf("status:deleted"), names("status:de"))
        assertEquals("Fixed values are offered without a server request", emptyList<String>(), tagSearches)
    }

    @Test fun aNegatedMetatagKeepsItsSignThroughCompletion() {
        assertEquals(listOf("rating:safe"), names("-rating:s"))
        val (text, cursor) = SearchCompletion.replace("cat -rating:s", 13, "rating:safe")
        assertEquals("cat -rating:safe ", text)
        assertEquals(text.length, cursor)
    }

    @Test fun aFileTypeTypedAsFlashSuggestsSwf() {
        assertEquals(listOf("type:swf"), names("type:flash"))
    }

    @Test fun aBareFileTypeIsOfferedAsATypeMetatagBeforeTags() {
        assertEquals(listOf("type:webm", "webm_tag"), names("webm"))
        assertEquals(listOf("webm"), tagSearches)
        assertEquals(TagCategory.META.id, suggest("webm").first().category)
        assertEquals(12, suggest("webm").last().count)
    }

    @Test fun theStartOfAMetatagNameSuggestsTheNameLeftOpenForAValue() {
        tags = emptyList()
        assertEquals(listOf("order:" to false), suggest("ord").map { it.name to it.complete })
        assertEquals("Bare terms shorter than three characters suggest nothing", emptyList<String>(), names("or"))
        assertEquals(listOf("ord"), tagSearches)
    }

    @Test fun aPickedNameWaitsForItsValueAndAPickedValueEndsTheTerm() {
        assertEquals("tag_1 order:" to 12, SearchCompletion.replace("tag_1 ord", 9, "order:", complete = false))
        assertEquals("tag_1 -order:score_asc " to 23, SearchCompletion.replace("tag_1 -order:sc", 15, "order:score_asc"))
        assertEquals("Only the token under the cursor is replaced", "order: cat" to 6, SearchCompletion.replace("ord cat", 2, "order:", complete = false))
    }

    @Test fun userMetatagsSuggestUserNamesOnceSearchable() {
        assertEquals(listOf("fav:fox_artist", "fav:foxtrot"), names("fav:fox"))
        assertEquals(listOf("user:fox_artist", "user:foxtrot"), names("-user:fox"))
        assertEquals("Short names do not search", emptyList<String>(), names("fav:fo"))
        assertEquals(listOf("fox", "fox"), userSearches)
    }

    @Test fun thePoolMetatagSuggestsPoolsByName() {
        assertEquals(listOf("pool:otter_adventures"), names("pool:otter"))
        assertEquals(listOf("otter"), poolSearches)
        assertEquals("Short pool values wait for more input", emptyList<String>(), names("pool:ot"))
    }

    @Test fun aTagCategoryMetatagSearchesItsValue() {
        tags = listOf(ApiTag(2, "wolf", 9, 5))
        assertEquals(listOf("wolf"), names("species:wol"))
        assertEquals(listOf("wol"), tagSearches)
        assertEquals(emptyList<String>(), names("species:wo"))
    }

    @Test fun unknownMetatagsAndFreeValueMetatagsSuggestNothing() {
        assertEquals(emptyList<String>(), names("score:>1"))
        assertEquals(emptyList<String>(), tagSearches)
    }

    @Test fun referenceTablesAreCopiedVerbatim() {
        assertEquals(78, Metatags.names.size)
        assertEquals("md5", Metatags.names.first())
        assertEquals("artverified", Metatags.names.last())
        assertEquals(56, Metatags.orderValues.size)
        assertEquals(listOf("jpg", "png", "gif", "swf", "webm", "mp4", "webp"), Metatags.fileTypeValues)
        assertEquals(setOf("order", "status", "rating", "locked", "child", "parent", "filetype", "type"), Metatags.staticValues.keys)
        assertEquals(14, Metatags.userNames.size)
    }
}
