package cc.neonteam.e1547.feature.posts

import cc.neonteam.e1547.feature.tags.TagCategory
import e1547.api.ApiPool
import e1547.api.ApiTag
import java.util.Locale

/** The reference's metatag tables (`lib/tag/data/meta.dart`), copied verbatim. */
object Metatags {
    val tagCategoryNames = listOf(
        "general", "artist", "contributor", "copyright", "character", "species", "invalid", "meta",
        "lore",
    )
    val names = listOf(
        "md5", "order", "limit", "child", "randseed", "ratinglocked", "notelocked", "statuslocked",
        "id", "filetype", "type", "rating", "description", "parent", "user", "user_id",
        "approver", "flagger", "deletedby", "delreason", "source", "status", "pool", "set",
        "search", "fav", "favoritedby", "note", "locked", "upvote", "votedup", "upvoted",
        "voteup", "downvote", "voteddown", "downvoted", "votedown", "voted", "vote", "width",
        "height", "mpixels", "ratio", "filesize", "duration", "score", "favcount", "date",
        "age", "change", "tagcount", "commenter", "comm", "noter", "noteupdater", "flagreason",
        "flagnote", "flaggedby", "gentags", "arttags", "conttags", "copytags", "chartags", "spectags",
        "invtags", "metatags", "lortags", "comment_count", "hassource", "hasdescription", "isparent", "ischild",
        "hasparent", "haschild", "haschildren", "inpool", "pending_replacements", "artverified",
    )
    val orderValues = listOf(
        "random", "hot", "general_tags", "general_tags_asc", "artist_tags", "artist_tags_asc",
        "contributor_tags", "contributor_tags_asc", "copyright_tags", "copyright_tags_asc", "character_tags", "character_tags_asc",
        "species_tags", "species_tags_asc", "invalid_tags", "invalid_tags_asc", "meta_tags", "meta_tags_asc",
        "lore_tags", "lore_tags_asc", "id", "id_desc", "score", "score_asc",
        "md5", "md5_asc", "favcount", "favcount_asc", "note", "note_asc",
        "mpixels", "mpixels_asc", "filesize", "filesize_asc", "tagcount", "tagcount_asc",
        "change", "change_asc", "duration", "duration_asc", "created", "created_asc",
        "updated", "updated_asc", "comment", "comment_asc", "comment_bumped", "comment_bumped_asc",
        "deleted", "deleted_asc", "flagged", "flagged_asc", "comment_count", "comment_count_asc",
        "portrait", "landscape",
    )
    val fileTypeValues = listOf("jpg", "png", "gif", "swf", "webm", "mp4", "webp")
    val staticValues = mapOf(
        "order" to orderValues,
        "status" to listOf("any", "deleted", "active", "pending", "flagged", "modqueue"),
        "rating" to listOf("safe", "questionable", "explicit"),
        "locked" to listOf("rating", "note", "status"),
        "child" to listOf("any", "none"),
        "parent" to listOf("any", "none"),
        "filetype" to fileTypeValues,
        "type" to fileTypeValues,
    )
    val fileTypeAliases = mapOf("flash" to "swf")
    val userNames = setOf(
        "user", "approver", "commenter", "comm", "noter", "noteupdater", "fav", "favoritedby",
        "flagger", "flaggedby", "deleter", "deletedby", "upvote", "downvote",
    )
    const val SUGGESTION_LIMIT = 10
    const val MIN_LENGTH = 3
}

/** A search completion. [name] excludes the `-`/`~` prefix, which completion keeps from the typed token.
 * An incomplete suggestion (a metatag name) leaves the cursor in the term for its value. */
data class TagSuggestion(val name: String, val category: Int? = null, val count: Int? = null, val complete: Boolean = true)

data class MetatagTerm(val metatag: String?, val value: String)

object MetatagSuggestions {
    /** Splits a typed term into a known metatag and its value; [term] may carry `-`/`~` operators. */
    fun split(term: String): MetatagTerm {
        val rest = term.trimStart('-', '~')
        val colon = rest.indexOf(':')
        if (colon > 0) {
            val name = rest.substring(0, colon).lowercase(Locale.ROOT)
            if (name in Metatags.names || name in Metatags.userNames || name in Metatags.tagCategoryNames) {
                return MetatagTerm(name, rest.substring(colon + 1))
            }
        }
        return MetatagTerm(null, rest)
    }

    fun staticMatches(metatag: String, value: String): List<String> {
        val options = Metatags.staticValues[metatag] ?: return emptyList()
        var typed = value.trim().lowercase(Locale.ROOT)
        if (metatag == "filetype" || metatag == "type") typed = Metatags.fileTypeAliases[typed] ?: typed
        return options.filter { typed.isEmpty() || it.startsWith(typed) }.map { "$metatag:$it" }.sorted().take(Metatags.SUGGESTION_LIMIT)
    }

    fun nameMatches(typed: String): List<String> {
        val value = typed.trim().lowercase(Locale.ROOT)
        if (value.length < Metatags.MIN_LENGTH) return emptyList()
        return Metatags.names.filter { it.startsWith(value) }.map { "$it:" }
    }

    /** The reference's `suggestTerm` for a search without a fixed category. */
    suspend fun suggest(term: String, tags: suspend (String) -> List<ApiTag>, pools: suspend (String) -> List<ApiPool>,
                        users: suspend (String) -> List<String>): List<TagSuggestion> {
        val (metatag, value) = split(term)
        val searchable = value.replace("*", "").trim().length >= Metatags.MIN_LENGTH
        fun named(name: String, complete: Boolean = true) = TagSuggestion(name, TagCategory.META.id, complete = complete)
        suspend fun found() = tags(value).map { TagSuggestion(it.name, it.category, it.count) }
        return when {
            metatag == null -> if (value.length < Metatags.MIN_LENGTH) emptyList() else
                staticMatches("type", value).map { named(it) } + found() + nameMatches(value).take(3).map { named(it, complete = false) }
            metatag in Metatags.staticValues -> staticMatches(metatag, value).map { named(it) }
            metatag in Metatags.userNames -> if (!searchable) emptyList() else users(value.trim()).map { named("$metatag:$it") }
            metatag == "pool" -> if (!searchable) emptyList() else pools(value.trim()).map { named("pool:${it.name}") }
            metatag in Metatags.tagCategoryNames -> if (!searchable) emptyList() else found()
            else -> emptyList()
        }
    }
}
