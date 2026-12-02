package e1547.api

import io.ktor.client.HttpClient
import io.ktor.client.HttpClientConfig
import io.ktor.client.plugins.HttpTimeout
import io.ktor.client.request.*
import io.ktor.client.request.forms.*
import io.ktor.client.statement.bodyAsText
import io.ktor.client.statement.HttpResponse
import io.ktor.http.*
import kotlinx.coroutines.*
import kotlinx.io.IOException
import kotlin.coroutines.CoroutineContext

public class ApiCall internal constructor(private val job: Job) {
    public fun cancel() { job.cancel() }
}

/** Session-scoped transport. Application state, persistence and mutation retry policy stay native. */
public class ApiClient internal constructor(
    private val http: HttpClient,
    private val config: ApiSessionConfig,
    context: CoroutineContext,
) {
    public constructor(config: ApiSessionConfig) : this(platformHttpClient(), config, Dispatchers.Default)
    public constructor(baseUrl: String, userAgent: String) : this(
        ApiSessionConfig(baseUrl, userAgent, null, null, null, emptyMap()),
    )
    internal constructor(http: HttpClient, baseUrl: String, userAgent: String, context: CoroutineContext) :
        this(http, ApiSessionConfig(baseUrl, userAgent, null, null, null, emptyMap()), context)

    private val scope = CoroutineScope(context + SupervisorJob(context[Job]))
    private val delivery = createDeliveryGate()

    public fun fetchPost(id: Long, completion: (PostResponse) -> Unit): ApiCall = perform(
        path = "/posts/$id.json", query = POST_FORMAT, completion = completion,
        decode = { PostResponse(post = PostDecoder.decode(it.body)) },
        failed = { PostResponse(error = it) },
    )

    public fun fetchAccount(username: String, completion: (AccountResponse) -> Unit): ApiCall = perform(
        path = "/users/${username.encodeURLPathPart()}.json", completion = completion,
        decode = { AccountResponse(account = AccountDecoder.decode(it.body)) },
        failed = { AccountResponse(error = it) },
    )

    public fun checkStatus(completion: (StatusResponse) -> Unit): ApiCall = perform(
        // e621 no longer serves /status.json; a one-post HEAD is the reference availability probe.
        path = "/posts.json", method = HttpMethod.Head, query = mapOf("limit" to "1"), completion = completion,
        decode = { StatusResponse(statusCode = it.status) }, failed = { StatusResponse(error = it) },
    )

    public fun fetchPosts(page: Int, limit: Int, query: Map<String, String>, completion: (PostsResponse) -> Unit): ApiCall = perform(
        path = "/posts.json", query = pageQuery(page, limit, query) + POST_FORMAT, completion = completion,
        decode = { PostsResponse(posts = WireDecoders.list(it.body, "posts").map(PostDecoder::fromObject), page = page) },
        failed = { PostsResponse(page = page, error = it) },
    )

    public fun fetchFavorites(page: Int, limit: Int, query: Map<String, String>, completion: (PostsResponse) -> Unit): ApiCall = perform(
        path = "/favorites.json", query = pageQuery(page, limit, query - "tags") + POST_FORMAT, completion = completion,
        decode = { PostsResponse(posts = WireDecoders.list(it.body, "posts").map(PostDecoder::fromObject), page = page) },
        failed = { PostsResponse(page = page, error = it) },
    )

    public fun fetchTags(page: Int, limit: Int, query: Map<String, String>, completion: (TagsResponse) -> Unit): ApiCall = perform(
        path = "/tags.json", query = pageQuery(page, limit, query), completion = completion,
        decode = { TagsResponse(tags = WireDecoders.list(it.body, "tags").map(WireDecoders::tag)) },
        failed = { TagsResponse(error = it) },
    )

    public fun autocompleteTags(search: String, completion: (TagsResponse) -> Unit): ApiCall = perform(
        path = "/tags/autocomplete.json", query = mapOf("search[name_matches]" to search), completion = completion,
        decode = { TagsResponse(tags = WireDecoders.list(it.body, "tags").map(WireDecoders::tag)) },
        failed = { TagsResponse(error = it) },
    )

    public fun previewTags(tags: String, completion: (TagPreviewResponse) -> Unit): ApiCall = perform(
        path = "/tags/preview.json", method = HttpMethod.Post,
        jsonBody = kotlinx.serialization.json.buildJsonObject { put("tags", kotlinx.serialization.json.JsonPrimitive(tags)) }.toString(),
        completion = completion,
        decode = { TagPreviewResponse(tags = WireDecoders.list(it.body, "tags").map(WireDecoders::preview)) },
        failed = { TagPreviewResponse(error = it) },
    )

    public fun fetchTagAliases(page: Int, limit: Int, query: Map<String, String>, completion: (TagAliasesResponse) -> Unit): ApiCall = perform(
        path = "/tag_aliases.json", query = pageQuery(page, limit, query), completion = completion,
        decode = { TagAliasesResponse(aliases = WireDecoders.list(it.body, "tag_aliases").map(WireDecoders::alias)) },
        failed = { TagAliasesResponse(error = it) },
    )

    public fun fetchPool(id: Long, completion: (PoolResponse) -> Unit): ApiCall = perform(
        path = "/pools/$id.json", completion = completion,
        decode = { PoolResponse(pool = WireDecoders.pool(WireDecoders.item(it.body, "pool"))) },
        failed = { PoolResponse(error = it) },
    )

    public fun fetchPools(page: Int, limit: Int, query: Map<String, String>, completion: (PoolsResponse) -> Unit): ApiCall = perform(
        path = "/pools.json", query = pageQuery(page, limit, query), completion = completion,
        decode = { PoolsResponse(pools = WireDecoders.list(it.body, "pools").map(WireDecoders::pool)) },
        failed = { PoolsResponse(error = it) },
    )

    public fun fetchArtistRecommendations(postId: Long, limit: Int?, completion: (PostSummariesResponse) -> Unit): ApiCall = perform(
        path = "/posts/$postId/similar/artist.json", query = limit?.let { mapOf("limit" to it.toString()) }.orEmpty(),
        completion = completion,
        decode = { PostSummariesResponse(posts = PostDecoder.similar(it.body)) },
        failed = { PostSummariesResponse(error = it) },
    )

    public fun addFavorite(postId: Long, completion: (StatusResponse) -> Unit): ApiCall = write(
        "/favorites.json", HttpMethod.Post, query = mapOf("post_id" to postId.toString()), completion = completion,
    )
    public fun removeFavorite(postId: Long, completion: (StatusResponse) -> Unit): ApiCall = write(
        "/favorites/$postId.json", HttpMethod.Delete, completion = completion,
    )
    public fun votePost(postId: Long, score: Int, noUnvote: Boolean, completion: (StatusResponse) -> Unit): ApiCall = write(
        "/posts/$postId/votes.json", HttpMethod.Post,
        query = mapOf("score" to score.toString(), "no_unvote" to noUnvote.toString()), completion = completion,
    )
    public fun editPost(postId: Long, fields: List<ApiFormField>, completion: (StatusResponse) -> Unit): ApiCall = write(
        "/posts/$postId.json", HttpMethod.Put, form = fields.associate { it.name to it.value.orEmpty() }, completion = completion,
    )
    public fun updateBlacklist(username: String, blacklistedTags: String, completion: (StatusResponse) -> Unit): ApiCall = write(
        "/users/${username.encodeURLPathPart()}.json", HttpMethod.Put,
        form = mapOf("user[blacklisted_tags]" to blacklistedTags), completion = completion,
    )
    public fun fetchUser(lookup: String, completion: (UserResponse) -> Unit): ApiCall = perform(
        "/users/${lookup.encodeURLPathPart()}.json", completion = completion,
        decode = { UserResponse(user = CommunityDecoder.user(WireDecoders.item(it.body, "user"))) },
        failed = { UserResponse(error = it) },
    )
    public fun fetchUsers(page: Int, limit: Int, query: Map<String, String>, completion: (UsersResponse) -> Unit): ApiCall = perform(
        "/users.json", query = pageQuery(page, limit, query), completion = completion,
        decode = { UsersResponse(users = WireDecoders.list(it.body, "users").map(CommunityDecoder::user)) },
        failed = { UsersResponse(error = it) },
    )
    public fun fetchWiki(lookup: String, completion: (WikiResponse) -> Unit): ApiCall = perform(
        "/wiki_pages/${lookup.encodeURLPathPart()}.json", completion = completion,
        decode = { WikiResponse(wiki = CommunityDecoder.wiki(WireDecoders.item(it.body, "wiki_page"))) },
        failed = { WikiResponse(error = it) },
    )
    public fun fetchWikis(page: Int, limit: Int, query: Map<String, String>, completion: (WikiListResponse) -> Unit): ApiCall = perform(
        "/wiki_pages.json", query = pageQuery(page, limit, query), completion = completion,
        decode = { WikiListResponse(pages = WireDecoders.list(it.body, "wiki_pages").map(CommunityDecoder::wiki)) },
        failed = { WikiListResponse(error = it) },
    )
    public fun fetchComment(id: Long, completion: (CommentResponse) -> Unit): ApiCall = perform(
        "/comments/$id.json", completion = completion,
        decode = { CommentResponse(comment = CommunityDecoder.comment(WireDecoders.item(it.body, "comment"))) },
        failed = { CommentResponse(error = it) },
    )
    public fun fetchComments(page: Int, limit: Int, query: Map<String, String>, completion: (CommentsResponse) -> Unit): ApiCall = perform(
        "/comments.json", query = pageQuery(page, limit, query), completion = completion,
        decode = { CommentsResponse(comments = WireDecoders.list(it.body, "comments").map(CommunityDecoder::comment)) },
        failed = { CommentsResponse(error = it) },
    )
    public fun createComment(postId: Long, body: String, completion: (StatusResponse) -> Unit): ApiCall = write(
        "/comments.json", HttpMethod.Post,
        form = mapOf("comment[post_id]" to postId.toString(), "comment[body]" to body), completion = completion,
    )
    public fun updateComment(id: Long, body: String, completion: (StatusResponse) -> Unit): ApiCall = write(
        "/comments/$id.json", HttpMethod.Patch, form = mapOf("comment[body]" to body), completion = completion,
    )
    public fun voteComment(id: Long, score: Int, noUnvote: Boolean, completion: (VoteResponse) -> Unit): ApiCall = perform(
        "/comments/$id/votes.json", method = HttpMethod.Post,
        query = mapOf("score" to score.toString(), "no_unvote" to noUnvote.toString()), completion = completion,
        decode = { VoteResponse(vote = CommunityDecoder.vote(WireDecoders.item(it.body, "vote"))) },
        failed = { VoteResponse(error = it) },
    )
    public fun fetchTopic(id: Long, completion: (TopicResponse) -> Unit): ApiCall = perform(
        "/forum_topics/$id.json", completion = completion,
        decode = { TopicResponse(topic = CommunityDecoder.topic(WireDecoders.item(it.body, "forum_topic"))) },
        failed = { TopicResponse(error = it) },
    )
    public fun fetchTopics(page: Int, limit: Int, query: Map<String, String>, completion: (TopicsResponse) -> Unit): ApiCall = perform(
        "/forum_topics.json", query = pageQuery(page, limit, query), completion = completion,
        decode = { TopicsResponse(topics = WireDecoders.list(it.body, "forum_topics").map(CommunityDecoder::topic)) },
        failed = { TopicsResponse(error = it) },
    )
    public fun fetchReply(id: Long, completion: (ReplyResponse) -> Unit): ApiCall = perform(
        "/forum_posts/$id.json", completion = completion,
        decode = { ReplyResponse(reply = CommunityDecoder.reply(WireDecoders.item(it.body, "forum_post"))) },
        failed = { ReplyResponse(error = it) },
    )
    public fun fetchReplies(page: Int, limit: Int, query: Map<String, String>, completion: (RepliesResponse) -> Unit): ApiCall = perform(
        "/forum_posts.json", query = pageQuery(page, limit, query), completion = completion,
        decode = { RepliesResponse(replies = WireDecoders.list(it.body, "forum_posts").map(CommunityDecoder::reply)) },
        failed = { RepliesResponse(error = it) },
    )
    public fun createReply(topicId: Long, body: String, completion: (StatusResponse) -> Unit): ApiCall = write(
        "/forum_posts.json", HttpMethod.Post,
        form = mapOf("forum_post[topic_id]" to topicId.toString(), "forum_post[body]" to body), completion = completion,
    )
    public fun updateReply(id: Long, body: String, completion: (StatusResponse) -> Unit): ApiCall = write(
        "/forum_posts/$id.json", HttpMethod.Patch, form = mapOf("forum_post[body]" to body), completion = completion,
    )
    public fun fetchFlags(page: Int, limit: Int, query: Map<String, String>, completion: (FlagsResponse) -> Unit): ApiCall = perform(
        "/post_flags.json", query = pageQuery(page, limit, query), completion = completion,
        decode = { FlagsResponse(flags = WireDecoders.list(it.body, "post_flags").map(CommunityDecoder::flag)) },
        failed = { FlagsResponse(error = it) },
    )
    public fun createFlag(postId: Long, reasonName: String, parentId: Long?, completion: (StatusResponse) -> Unit): ApiCall = write(
        "/post_flags.json", HttpMethod.Post,
        query = buildMap {
            put("post_flag[post_id]", postId.toString()); put("post_flag[reason_name]", reasonName)
            if (reasonName == "inferior" && parentId != null) put("post_flag[parent_id]", parentId.toString())
        }, completion = completion,
    )
    public fun createTicket(type: String, itemId: Long, reason: String, reportReason: Int?, completion: (StatusResponse) -> Unit): ApiCall = perform(
        "/tickets", method = HttpMethod.Post, acceptTicketRedirect = true,
        query = buildMap {
            put("ticket[qtype]", type); put("ticket[disp_id]", itemId.toString()); put("ticket[reason]", reason)
            if (reportReason != null) put("ticket[report_reason]", reportReason.toString())
        }, completion = completion,
        decode = { StatusResponse(statusCode = it.status) }, failed = { StatusResponse(error = it) },
    )

    private fun write(path: String, method: HttpMethod, query: Map<String, String> = emptyMap(),
        form: Map<String, String>? = null, completion: (StatusResponse) -> Unit): ApiCall = perform(
        path, method, query, form, completion = completion,
        decode = { StatusResponse(statusCode = it.status) }, failed = { StatusResponse(error = it) },
    )

    /** Opts into the current post shape with tags grouped by category, as the reference client does. */
    private val POST_FORMAT = mapOf("v2" to "true", "mode" to "extended")

    private fun pageQuery(page: Int, limit: Int, query: Map<String, String>): Map<String, String> =
        query + mapOf("page" to page.toString(), "limit" to limit.toString())

    internal data class WireReply(val status: Int, val body: String)

    internal fun <T> perform(
        path: String,
        method: HttpMethod = HttpMethod.Get,
        query: Map<String, String> = emptyMap(),
        form: Map<String, String>? = null,
        jsonBody: String? = null,
        acceptTicketRedirect: Boolean = false,
        completion: (T) -> Unit,
        decode: (WireReply) -> T,
        failed: (ApiFailure) -> T,
    ): ApiCall {
        require(path.startsWith('/') && !path.startsWith("//") && '?' !in path && '#' !in path)
        if (delivery.isClosed) {
            completion(failed(ApiFailure(ApiErrorKind.CLOSED, message = "Client closed")))
            return ApiCall(Job().apply { complete() })
        }
        config.validationFailure?.let {
            delivery.deliver { completion(failed(it)) }
            return ApiCall(Job().apply { complete() })
        }
        val job = scope.launch(start = CoroutineStart.UNDISPATCHED) {
            val result = try {
                ensureActive()
                // Paths are endpoint-owned and redirects are never followed. Secrets stay on this origin.
                val (response, body) = requestWithReadRecovery(method) { http.request(config.baseUrl + path) {
                    this.method = method
                    url { query.forEach { (key, value) -> parameters.append(key, value) } }
                    config.headersForUrl(config.baseUrl + path).forEach { (key, value) -> headers[key] = value }
                    headers[HttpHeaders.Accept] = "application/json"
                    if (form != null) setBody(MultiPartFormDataContent(formData {
                        form.forEach { (key, value) -> append(key, value) }
                    }))
                    if (jsonBody != null) { contentType(ContentType.Application.Json); setBody(jsonBody) }
                } }
                val classified = ChallengeClassifier.failure(response.status.value, response.headers, body)
                val failure = when {
                    classified?.kind == ApiErrorKind.CHALLENGE -> classified
                    acceptTicketRedirect && response.status.value == 302 -> null
                    acceptTicketRedirect -> classified ?: ApiFailure(ApiErrorKind.HTTP, response.status.value, "Unexpected API status")
                    else -> classified
                }
                if (failure != null) failed(failure) else try {
                    decode(WireReply(response.status.value, body))
                } catch (error: CancellationException) { throw error }
                catch (error: Exception) { failed(ApiFailure(ApiErrorKind.INVALID_RESPONSE, message = "Invalid API response")) }
            } catch (error: CancellationException) {
                failed(ApiFailure(ApiErrorKind.CANCELLED, message = "Request cancelled"))
            } catch (error: Exception) {
                failed(ApiFailure(ApiErrorKind.TRANSPORT, message = "Transport request failed"))
            }
            delivery.deliver {
                completion(if (!isActive) failed(ApiFailure(ApiErrorKind.CANCELLED, message = "Request cancelled")) else result)
            }
        }
        return ApiCall(job)
    }

    /** Recover one failed read connection; HTTP failures, decoding and writes never enter recovery. */
    private suspend fun requestWithReadRecovery(method: HttpMethod, send: suspend () -> HttpResponse): Pair<HttpResponse, String> {
        var response: HttpResponse? = null
        suspend fun attempt(): Pair<HttpResponse, String> {
            response = null
            val next = send()
            response = next
            return next to next.bodyAsText()
        }
        return try { attempt() } catch (error: IOException) {
            currentCoroutineContext().ensureActive()
            if (method != HttpMethod.Get && method != HttpMethod.Head || response?.status?.isSuccess() == false) throw error
            // A second IOException propagates to the existing typed transport failure.
            attempt()
        }
    }

    public fun close() {
        delivery.close()
        scope.cancel()
        http.close()
    }
}

internal expect fun platformHttpClient(): HttpClient

internal fun HttpClientConfig<*>.configureApiClient() {
    expectSuccess = false
    followRedirects = false
    install(HttpTimeout) {
        requestTimeoutMillis = 30_000
        connectTimeoutMillis = 15_000
    }
}
