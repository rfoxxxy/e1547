package e1547.api

public enum class ApiErrorKind {
    HTTP, TRANSPORT, INVALID_RESPONSE, CANCELLED, CLOSED,
    AUTHENTICATION, FORBIDDEN, NOT_FOUND, RATE_LIMITED, VALIDATION, CHALLENGE,
}

public data class ApiFailure(
    val kind: ApiErrorKind,
    val statusCode: Int? = null,
    val message: String,
    val retryAfterSeconds: Int? = null,
)

public data class MediaVariant(
    val url: String,
    val container: String?,
    val codec: String?,
    val width: Int?,
    val height: Int?,
    val fps: Double?,
    val role: String,
)

public data class ApiPost(
    val id: Long,
    val previewUrl: String?,
    val fileUrl: String?,
    val mediaVariants: List<MediaVariant>,
    val sampleUrl: String? = null,
    val width: Int = 0,
    val height: Int = 0,
    val fileExtension: String = "",
    val fileSize: Long = 0,
    val tags: Map<String, List<String>> = emptyMap(),
    val uploaderId: Long = 0,
    val uploaderName: String? = null,
    val createdAt: String = "",
    val updatedAt: String? = null,
    val score: Int = 0,
    val vote: Int? = null,
    val deleted: Boolean = false,
    val rating: String = "s",
    val favoriteCount: Int = 0,
    val favorited: Boolean = false,
    val commentCount: Int = 0,
    val description: String = "",
    val sources: List<String> = emptyList(),
    val poolIds: List<Long> = emptyList(),
    val parentId: Long? = null,
    val children: List<Long> = emptyList(),
    val hasChildren: Boolean = false,
    val deletionReason: String? = null,
    val favoriteStateKnown: Boolean = true,
)

public data class PostResponse(val post: ApiPost? = null, val error: ApiFailure? = null)

/** The reduced post e621 returns from similarity endpoints: flat tags, no media variants or relations. */
public data class ApiPostSummary(
    val id: Long,
    val previewUrl: String?,
    val sampleUrl: String?,
    val fileUrl: String?,
    val width: Int,
    val height: Int,
    val fileExtension: String,
    val fileSize: Long,
    val tags: List<String>,
    val rating: String,
    val uploaderId: Long,
    val uploaderName: String?,
    val createdAt: String,
    val score: Int,
    val favoriteCount: Int,
    val favorited: Boolean,
    val commentCount: Int,
    val deleted: Boolean,
    val poolIds: List<Long>,
)

public data class PostSummariesResponse(val posts: List<ApiPostSummary> = emptyList(), val error: ApiFailure? = null)

public data class ApiAccount(
    val id: Long,
    val name: String,
    val avatarId: Long?,
    val hasCroppedAvatar: Boolean,
    val blacklistedTags: String?,
    val perPage: Int?,
    val level: Int?,
    val levelString: String?,
)

public data class AccountResponse(val account: ApiAccount? = null, val error: ApiFailure? = null)
public data class StatusResponse(val statusCode: Int? = null, val error: ApiFailure? = null)

public data class PostsResponse(
    val posts: List<ApiPost> = emptyList(),
    val page: Int,
    val rawCount: Int = posts.size,
    val error: ApiFailure? = null,
)

public data class ApiTag(val id: Long, val name: String, val count: Int, val category: Int)
public data class TagsResponse(val tags: List<ApiTag> = emptyList(), val error: ApiFailure? = null)
public data class ApiTagPreview(
    val id: Long?, val name: String, val category: Int?, val postCount: Int?,
    val implies: List<String>, val alias: String?, val resolved: String?,
)
public data class TagPreviewResponse(val tags: List<ApiTagPreview> = emptyList(), val error: ApiFailure? = null)
public data class ApiTagAlias(val id: Long, val antecedentName: String, val consequentName: String, val status: String)
public data class TagAliasesResponse(val aliases: List<ApiTagAlias> = emptyList(), val error: ApiFailure? = null)

public data class ApiPool(
    val id: Long, val name: String, val description: String, val postIds: List<Long>,
    val postCount: Int, val active: Boolean, val createdAt: String, val updatedAt: String?,
)
public data class PoolResponse(val pool: ApiPool? = null, val error: ApiFailure? = null)
public data class PoolsResponse(val pools: List<ApiPool> = emptyList(), val error: ApiFailure? = null)
