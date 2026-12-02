package cc.neonteam.e1547.feature.community

import kotlinx.serialization.Serializable

@Serializable enum class ConversationKind { COMMENTS, COMMENT, TOPICS, TOPIC, REPLIES, REPLY }
@Serializable data class ConversationLocation(val id: Long? = null, val query: Map<String, String> = emptyMap())
@Serializable data class MessageTarget(val forum: Boolean, val parentId: Long, val editId: Long? = null, val quoteId: Long? = null)
@Serializable data class ReportTarget(val type: String, val id: Long, val deletionFlag: Boolean = false)

data class ConversationFilters(val text: String = "", val creator: String = "", val postTags: String = "",
    val order: String = "", val category: Int? = null, val sticky: Boolean? = null, val locked: Boolean? = null,
    val groupComments: Boolean = true, val showTagEditing: Boolean = false) {
    fun query(kind: ConversationKind, id: Long?): Map<String, String> = buildMap {
        fun field(key: String, value: String) { if (value.isNotBlank()) put(key, value) }
        when (kind) {
            ConversationKind.TOPICS -> {
                field("search[title_matches]", text)
                category?.let { put("search[category_id]", it.toString()) }
                sticky?.let { put("search[is_sticky]", it.toString()) }
                locked?.let { put("search[is_locked]", it.toString()) }
            }
            ConversationKind.TOPIC, ConversationKind.REPLIES, ConversationKind.REPLY -> {
                id?.let { put("search[topic_id]", it.toString()) }
                field("search[body_matches]", text); field("search[creator_name]", creator)
            }
            ConversationKind.COMMENTS, ConversationKind.COMMENT -> {
                id?.let { put("search[post_id]", it.toString()) }
                field("search[body_matches]", text); field("search[creator_name]", creator)
                field("search[post_tags_match]", postTags)
                if (!groupComments) put("group_by", "comment")
            }
        }
        field("search[order]", order)
    }
}

fun conversationFilters(kind: ConversationKind, id: Long?, query: Map<String, String>): ConversationFilters = ConversationFilters(
    text = query[if (kind == ConversationKind.TOPICS) "search[title_matches]" else "search[body_matches]"].orEmpty(),
    creator = query["search[creator_name]"].orEmpty(), postTags = query["search[post_tags_match]"].orEmpty(),
    order = query["search[order]"] ?: if (kind in setOf(ConversationKind.TOPIC, ConversationKind.REPLY, ConversationKind.REPLIES) || kind == ConversationKind.COMMENTS && id != null) "id_asc" else "",
    category = query["search[category_id]"]?.toIntOrNull(), sticky = query["search[is_sticky]"]?.toBooleanStrictOrNull(), locked = query["search[is_locked]"]?.toBooleanStrictOrNull(),
    groupComments = query["group_by"] != "comment" && !(kind == ConversationKind.COMMENTS && id != null),
)

/** Reference quote behavior removes the first attributed quote before wrapping the reply. */
fun attributedQuote(name: String, creatorId: Long, body: String): String {
    val stripped = Regex("\\[quote\\]\\\"[\\s\\S]*?\\\":/user(s|/show)/\\d* said:[\\s\\S]*?\\[/quote\\]")
        .replaceFirst(body, "").trim()
    return "[quote]\"$name\":/users/$creatorId said:\n$stripped[/quote]\n"
}

fun blockedAuthor(blacklist: String, id: Long): Boolean = blacklist.lineSequence().any { it.trim() == "user:$id" }
