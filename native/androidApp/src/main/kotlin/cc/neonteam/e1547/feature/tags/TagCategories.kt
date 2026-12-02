package cc.neonteam.e1547.feature.tags

import cc.neonteam.e1547.core.storage.SavedExpressionRecord
import cc.neonteam.e1547.core.storage.SavedExpressionType
import cc.neonteam.e1547.core.storage.byExpression
import java.util.Locale

/** e621 tag categories with the reference's per-brightness colors. */
enum class TagCategory(val id: Int, val light: Long, val dark: Long) {
    GENERAL(0, 0xFF4A9BE0, 0xFF9CC9F0),
    SPECIES(5, 0xFFFF7A1A, 0xFFFF8A3D),
    CHARACTER(4, 0xFF2DB84A, 0xFF66CC6E),
    COPYRIGHT(3, 0xFFD63ADF, 0xFFE366F0),
    META(7, 0xFF4A4A4A, 0xFFF5F5F5),
    LORE(8, 0xFF1F8A46, 0xFF2E9E4F),
    ARTIST(1, 0xFFF7B500, 0xFFFFCA28),
    CONTRIBUTOR(2, 0xFFA3A3A3, 0xFFA8A8A8),
    INVALID(6, 0xFFF0384F, 0xFFFF4D6A);

    /** The wire name used as a post's tag map key. */
    val key: String get() = name.lowercase(Locale.ROOT)
    fun argb(dark: Boolean): Long = if (dark) this.dark else light

    companion object {
        fun byId(id: Int?): TagCategory? = entries.firstOrNull { it.id == id }
        fun byName(name: String): TagCategory? = entries.firstOrNull { it.key == name.lowercase(Locale.ROOT) }
    }
}

object ArtistTags {
    private val warnings = setOf("epilepsy_warning", "conditional_dnp", "sound_warning", "avoid_posting")
    /** The reference's artist filter: warning pseudo-artists are not artists. */
    fun filter(artists: List<String>): List<String> = artists.filterNot { it in warnings }
    /** One artist searches the tag itself; several search any of them. */
    fun search(artists: List<String>): String = artists.singleOrNull() ?: artists.joinToString(" ") { "~$it" }
}

enum class TagMark { BLOCKED, NOTIFY, UPDATE, BOOKMARK }

/** A tag that is a whole blacklist line is marked blocked; otherwise a follow of exactly that tag shows its type. */
fun tagMark(tag: String, blacklist: List<String>?, follows: List<SavedExpressionRecord>): TagMark? {
    if (blacklist.orEmpty().any { it.trim() == tag }) return TagMark.BLOCKED
    return when (follows.byExpression(tag)?.type) {
        SavedExpressionType.NOTIFY -> TagMark.NOTIFY
        SavedExpressionType.UPDATE -> TagMark.UPDATE
        SavedExpressionType.BOOKMARK -> TagMark.BOOKMARK
        null -> null
    }
}
