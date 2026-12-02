package e1547.api

import kotlinx.serialization.json.JsonObject

internal object CommunityDecoder {
    fun user(v: JsonObject) = ApiUser(
        id = requireNotNull(v.long("id")), name = requireNotNull(v.string("name")),
        avatarId = v.long("avatar_id"), hasCroppedAvatar = v.bool("has_cropped_avatar") ?: false,
        about = v.string("profile_about"), artInfo = v.string("profile_artinfo"),
        createdAt = v.string("created_at").orEmpty(), levelString = v.string("level_string").orEmpty(),
        favoriteCount = v.int("favorite_count") ?: 0, postUpdateCount = v.int("post_update_count") ?: 0,
        postUploadCount = v.int("post_upload_count") ?: 0, forumPostCount = v.int("forum_post_count") ?: 0,
        commentCount = v.int("comment_count") ?: 0,
        poolUpdateCount = v.int("pool_version_count"), artistUpdateCount = v.int("artist_version_count"),
        wikiUpdateCount = v.int("wiki_page_version_count"), noteUpdateCount = v.int("note_update_count"),
        uploadKarma = v.int("upload_karma"), uploadSlots = v.int("upload_slots"),
        positiveFeedbackCount = v.int("positive_feedback_count"), neutralFeedbackCount = v.int("neutral_feedback_count"),
        negativeFeedbackCount = v.int("negative_feedback_count"),
        canApprovePosts = v.bool("can_approve_posts") ?: false, canUploadFree = v.bool("can_upload_free") ?: false,
        banned = v.bool("is_banned") ?: false, verified = v.bool("is_verified") ?: true,
    )
    fun wiki(v: JsonObject) = ApiWiki(
        id = requireNotNull(v.long("id")), title = requireNotNull(v.string("title")),
        body = requireNotNull(v.string("body")), createdAt = v.string("created_at").orEmpty(),
        updatedAt = v.string("updated_at"), otherNames = v.strings("other_names"), locked = v.bool("is_locked") ?: false,
    )
    fun comment(v: JsonObject) = ApiComment(
        id = requireNotNull(v.long("id")), postId = requireNotNull(v.long("post_id")), body = requireNotNull(v.string("body")),
        createdAt = v.string("created_at").orEmpty(), updatedAt = v.string("updated_at"),
        creatorId = requireNotNull(v.long("creator_id")), creatorName = v.string("creator_name").orEmpty(),
        score = v.int("score") ?: 0, vote = v.int("vote"), warning = v.string("warning_type"), hidden = v.bool("is_hidden") ?: false,
    )
    fun topic(v: JsonObject) = ApiTopic(
        id = requireNotNull(v.long("id")), title = requireNotNull(v.string("title")),
        creatorId = requireNotNull(v.long("creator_id")), creatorName = v.string("creator_name").orEmpty(),
        createdAt = v.string("created_at").orEmpty(), updaterId = v.long("updater_id"), updaterName = v.string("updater_name"),
        updatedAt = v.string("updated_at"), responseCount = v.int("response_count") ?: 0,
        sticky = v.bool("is_sticky") ?: false, locked = v.bool("is_locked") ?: false,
        hidden = v.bool("is_hidden") ?: false, categoryId = v.int("category_id") ?: 0,
    )
    fun reply(v: JsonObject) = ApiReply(
        id = requireNotNull(v.long("id")), topicId = requireNotNull(v.long("topic_id")), body = requireNotNull(v.string("body")),
        creatorId = requireNotNull(v.long("creator_id")), creatorName = v.string("creator_name").orEmpty(),
        createdAt = v.string("created_at").orEmpty(), updaterId = v.long("updater_id"), updaterName = v.string("updater_name"),
        updatedAt = v.string("updated_at"), warning = v.string("warning_type"), hidden = v.bool("is_hidden") ?: false,
    )
    fun flag(v: JsonObject) = ApiFlag(
        id = requireNotNull(v.long("id")), postId = requireNotNull(v.long("post_id")),
        createdAt = v.string("created_at").orEmpty(), updatedAt = v.string("updated_at"),
        reason = v.string("reason").orEmpty(), creatorId = v.long("creator_id") ?: 0,
        resolved = v.bool("is_resolved") ?: false, deletion = v.bool("is_deletion") ?: false, type = v.string("type").orEmpty(),
    )
    fun vote(v: JsonObject) = ApiVote(requireNotNull(v.int("score")), requireNotNull(v.int("our_score")))
}
