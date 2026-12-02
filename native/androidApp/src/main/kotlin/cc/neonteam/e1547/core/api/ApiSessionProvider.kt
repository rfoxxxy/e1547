package cc.neonteam.e1547.core.api

import cc.neonteam.e1547.core.identity.IdentitySecrets
import cc.neonteam.e1547.core.logs.AppLog
import cc.neonteam.e1547.core.storage.IdentitySummary
import e1547.api.*
import javax.inject.Inject
import javax.inject.Singleton
import kotlin.coroutines.resume
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.suspendCancellableCoroutine

const val APP_USER_AGENT = "e1547/0.1.0 (Android; cc.neonteam.e1547)"

data class NativeSession(val generation: Long, val identity: IdentitySummary, val client: ApiClient, val config: ApiSessionConfig)

@Singleton
class ApiSessionProvider @Inject constructor() {
    private var generation = 0L
    private val mutable = MutableStateFlow<NativeSession?>(null)
    val session = mutable.asStateFlow()

    @Synchronized
    fun replace(identity: IdentitySummary, secrets: IdentitySecrets): NativeSession {
        invalidate()
        val config = config(identity.host, identity.username, secrets)
        return NativeSession(generation, identity, ApiClient(config), config).also {
            mutable.value = it
            AppLog.session("opened", generation)
        }
    }
    @Synchronized
    fun invalidate() {
        mutable.value?.client?.close()
        mutable.value = null
        generation++
        AppLog.session("closed", generation)
    }
    fun isCurrent(value: NativeSession): Boolean = mutable.value === value

    companion object {
        fun config(host: String, username: String, secrets: IdentitySecrets) = ApiSessionConfig(
            baseUrl = host, userAgent = APP_USER_AGENT, username = username.takeIf(String::isNotEmpty),
            apiKey = secrets.apiKey, cookie = secrets.cookie, headers = secrets.headers,
        )
    }
}

suspend fun ApiClient.awaitStatus(): StatusResponse = suspendCancellableCoroutine { continuation ->
    val call = checkStatus { if (continuation.isActive) continuation.resume(it) }
    continuation.invokeOnCancellation { call.cancel() }
}
suspend fun ApiClient.awaitAccount(username: String): AccountResponse = suspendCancellableCoroutine { continuation ->
    val call = fetchAccount(username) { if (continuation.isActive) continuation.resume(it) }
    continuation.invokeOnCancellation { call.cancel() }
}
suspend fun ApiClient.awaitPost(id: Long): PostResponse = suspendCancellableCoroutine { continuation ->
    val call = fetchPost(id) { if (continuation.isActive) continuation.resume(it) }
    continuation.invokeOnCancellation { call.cancel() }
}
suspend fun ApiClient.awaitPosts(page: Int, limit: Int, query: Map<String, String>): PostsResponse = suspendCancellableCoroutine { continuation ->
    val call = fetchPosts(page, limit, query) { if (continuation.isActive) continuation.resume(it) }
    continuation.invokeOnCancellation { call.cancel() }
}
suspend fun ApiClient.awaitAutocomplete(search: String): TagsResponse = suspendCancellableCoroutine { continuation ->
    val call = autocompleteTags(search) { if (continuation.isActive) continuation.resume(it) }
    continuation.invokeOnCancellation { call.cancel() }
}

suspend fun ApiClient.awaitFavorites(page: Int, limit: Int): PostsResponse = awaitApi { fetchFavorites(page, limit, emptyMap(), it) }
suspend fun ApiClient.awaitFavorite(id: Long, favorite: Boolean): StatusResponse = awaitApi { if (favorite) addFavorite(id, it) else removeFavorite(id, it) }
suspend fun ApiClient.awaitVote(id: Long, score: Int, noUnvote: Boolean = false): StatusResponse = awaitApi { votePost(id, score, noUnvote, it) }
suspend fun ApiClient.awaitEdit(id: Long, fields: List<ApiFormField>): StatusResponse = awaitApi { editPost(id, fields, it) }
suspend fun ApiClient.awaitPool(id: Long): PoolResponse = awaitApi { fetchPool(id, it) }
suspend fun ApiClient.awaitPools(page: Int, query: Map<String, String>, limit: Int = 40): PoolsResponse = awaitApi { fetchPools(page, limit, query, it) }
suspend fun ApiClient.awaitUsers(page: Int, query: Map<String, String>, limit: Int): UsersResponse = awaitApi { fetchUsers(page, limit, query, it) }
suspend fun ApiClient.awaitArtistRecommendations(id: Long): PostSummariesResponse = awaitApi { fetchArtistRecommendations(id, null, it) }
suspend fun ApiClient.awaitTagPreview(tags: String): TagPreviewResponse = awaitApi { previewTags(tags, it) }

internal suspend fun <T> awaitApi(start: ((T) -> Unit) -> ApiCall): T = suspendCancellableCoroutine { continuation ->
    val call = start { if (continuation.isActive) continuation.resume(it) }
    continuation.invokeOnCancellation { call.cancel() }
}
