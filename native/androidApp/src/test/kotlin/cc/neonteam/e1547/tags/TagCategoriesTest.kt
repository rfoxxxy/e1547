package cc.neonteam.e1547.tags

import cc.neonteam.e1547.core.storage.SavedExpressionRecord
import cc.neonteam.e1547.core.storage.SavedExpressionType
import cc.neonteam.e1547.feature.tags.*
import org.junit.Assert.*
import org.junit.Test

class TagCategoriesTest {
    @Test fun categoryColorsMatchTheReferenceForEachBrightness() {
        val expected = mapOf(
            "general" to (0xFF4A9BE0 to 0xFF9CC9F0), "species" to (0xFFFF7A1A to 0xFFFF8A3D),
            "character" to (0xFF2DB84A to 0xFF66CC6E), "copyright" to (0xFFD63ADF to 0xFFE366F0),
            "meta" to (0xFF4A4A4A to 0xFFF5F5F5), "lore" to (0xFF1F8A46 to 0xFF2E9E4F),
            "artist" to (0xFFF7B500 to 0xFFFFCA28), "contributor" to (0xFFA3A3A3 to 0xFFA8A8A8),
            "invalid" to (0xFFF0384F to 0xFFFF4D6A),
        )
        assertEquals(expected.keys, TagCategory.entries.map { it.key }.toSet())
        expected.forEach { (name, colors) ->
            val category = requireNotNull(TagCategory.byName(name)) { name }
            assertEquals(name, colors.first, category.argb(dark = false))
            assertEquals(name, colors.second, category.argb(dark = true))
        }
        listOf(false, true).forEach { dark -> assertEquals(TagCategory.entries.size, TagCategory.entries.map { it.argb(dark) }.toSet().size) }
    }

    @Test fun categoriesResolveByWireIdAndName() {
        assertEquals(mapOf(0 to "general", 1 to "artist", 2 to "contributor", 3 to "copyright", 4 to "character",
            5 to "species", 6 to "invalid", 7 to "meta", 8 to "lore"), (0..8).associateWith { TagCategory.byId(it)?.key })
        assertNull(TagCategory.byId(9)); assertNull(TagCategory.byId(null))
        assertEquals(TagCategory.ARTIST, TagCategory.byName("Artist"))
        assertNull(TagCategory.byName("people"))
    }

    @Test fun artistFilterDropsOnlyTheReferenceWarnings() {
        assertEquals(listOf("zebra", "alpha"), ArtistTags.filter(listOf("conditional_dnp", "zebra", "epilepsy_warning", "avoid_posting", "alpha", "sound_warning")))
        assertEquals(emptyList<String>(), ArtistTags.filter(listOf("avoid_posting")))
        assertEquals("zebra", ArtistTags.search(listOf("zebra")))
        assertEquals("~zebra ~alpha", ArtistTags.search(listOf("zebra", "alpha")))
    }

    @Test fun marksShowTheBlacklistBeforeTheFollowType() {
        fun follow(expression: String, type: SavedExpressionType) = SavedExpressionRecord(identityId = "one", expression = expression, type = type)
        val follows = listOf(follow("notified_tag", SavedExpressionType.NOTIFY), follow("updated_tag", SavedExpressionType.UPDATE),
            follow("saved_tag", SavedExpressionType.BOOKMARK), follow("blocked_tag", SavedExpressionType.NOTIFY), follow("cat dog", SavedExpressionType.UPDATE))
        val blacklist = listOf("blocked_tag", "young -rating:s", "")
        assertEquals(TagMark.BLOCKED, tagMark("blocked_tag", blacklist, follows))
        assertEquals(TagMark.NOTIFY, tagMark("notified_tag", blacklist, follows))
        assertEquals(TagMark.UPDATE, tagMark("updated_tag", blacklist, follows))
        assertEquals(TagMark.BOOKMARK, tagMark("saved_tag", blacklist, follows))
        assertNull("Only a whole blacklist line marks a tag", tagMark("young", blacklist, follows))
        assertNull("Only a whole follow expression marks a tag", tagMark("cat", blacklist, follows))
        assertNull(tagMark("plain_tag", blacklist, follows))
        assertEquals(TagMark.NOTIFY, tagMark("blocked_tag", null, follows))
    }
}
