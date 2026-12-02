package e1547.api

/** A present null field is serialized as an empty multipart field (for example clearing a parent). */
public data class ApiFormField(val name: String, val value: String?)
public data class ApiVote(val score: Int, val ourScore: Int)
public data class VoteResponse(val vote: ApiVote? = null, val error: ApiFailure? = null)

public data class ApiUser(
    val id: Long, val name: String, val avatarId: Long?, val hasCroppedAvatar: Boolean,
    val about: String?, val artInfo: String?, val createdAt: String, val levelString: String,
    val favoriteCount: Int, val postUpdateCount: Int, val postUploadCount: Int,
    val forumPostCount: Int, val commentCount: Int,
    // Extended profile stats; nullable counts are absent for users the account may not inspect.
    val poolUpdateCount: Int? = null, val artistUpdateCount: Int? = null, val wikiUpdateCount: Int? = null,
    val noteUpdateCount: Int? = null, val uploadKarma: Int? = null, val uploadSlots: Int? = null,
    val positiveFeedbackCount: Int? = null, val neutralFeedbackCount: Int? = null, val negativeFeedbackCount: Int? = null,
    val canApprovePosts: Boolean = false, val canUploadFree: Boolean = false, val banned: Boolean = false, val verified: Boolean = true,
)
public data class UserResponse(val user: ApiUser? = null, val error: ApiFailure? = null)
public data class UsersResponse(val users: List<ApiUser> = emptyList(), val error: ApiFailure? = null)

public data class ApiWiki(
    val id: Long, val title: String, val body: String, val createdAt: String,
    val updatedAt: String?, val otherNames: List<String>, val locked: Boolean,
)
public data class WikiResponse(val wiki: ApiWiki? = null, val error: ApiFailure? = null)
public data class WikiListResponse(val pages: List<ApiWiki> = emptyList(), val error: ApiFailure? = null)

public data class ApiComment(
    val id: Long, val postId: Long, val body: String, val createdAt: String, val updatedAt: String?,
    val creatorId: Long, val creatorName: String, val score: Int, val vote: Int?,
    val warning: String?, val hidden: Boolean,
)
public data class CommentResponse(val comment: ApiComment? = null, val error: ApiFailure? = null)
public data class CommentsResponse(val comments: List<ApiComment> = emptyList(), val error: ApiFailure? = null)

public data class ApiTopic(
    val id: Long, val title: String, val creatorId: Long, val creatorName: String,
    val createdAt: String, val updaterId: Long?, val updaterName: String?, val updatedAt: String?,
    val responseCount: Int, val sticky: Boolean, val locked: Boolean, val hidden: Boolean, val categoryId: Int,
)
public data class TopicResponse(val topic: ApiTopic? = null, val error: ApiFailure? = null)
public data class TopicsResponse(val topics: List<ApiTopic> = emptyList(), val error: ApiFailure? = null)

public data class ApiReply(
    val id: Long, val topicId: Long, val body: String, val creatorId: Long, val creatorName: String,
    val createdAt: String, val updaterId: Long?, val updaterName: String?, val updatedAt: String?,
    val warning: String?, val hidden: Boolean,
)
public data class ReplyResponse(val reply: ApiReply? = null, val error: ApiFailure? = null)
public data class RepliesResponse(val replies: List<ApiReply> = emptyList(), val error: ApiFailure? = null)

public data class ApiFlag(
    val id: Long, val postId: Long, val createdAt: String, val updatedAt: String?,
    val reason: String, val creatorId: Long, val resolved: Boolean, val deletion: Boolean, val type: String,
)
public data class FlagsResponse(val flags: List<ApiFlag> = emptyList(), val error: ApiFailure? = null)
