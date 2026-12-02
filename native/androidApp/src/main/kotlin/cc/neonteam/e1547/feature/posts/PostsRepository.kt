package cc.neonteam.e1547.feature.posts

import cc.neonteam.e1547.core.api.NativeSession
import cc.neonteam.e1547.core.logs.AppLog
import cc.neonteam.e1547.core.logs.DiagnosticLevel
import e1547.api.ApiFailure
import e1547.api.ApiPost
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.json.JsonPrimitive

data class CatalogLoad(val loading: Boolean = false, val exhausted: Boolean = false, val error: ApiFailure? = null)
data class ViewerContext(val sourceId: String, val identityId: String, val revision: Long, val generation: Long, val query: String,
    val posts: List<ApiPost>, val initialId: Long, val load: CatalogLoad, val canEditQuery: Boolean) {
    internal fun matches(session: NativeSession?) = session != null && identityId == session.identity.id &&
        revision == session.identity.revision && generation == session.generation
}

/** In-memory viewer continuity. No persistent server-response catalog or media BLOBs. */
@Singleton
class PostsRepository @Inject constructor() {
    private var cacheSession: String? = null
    private var clock = 0L
    private val versions = mutableMapOf<Long, Long>()
    private val pendingWrites = mutableSetOf<Long>()
    private val mutablePosts = MutableStateFlow<Map<Long, ApiPost>>(emptyMap())
    val posts = mutablePosts.asStateFlow()
    private val mutableViewer = MutableStateFlow<ViewerContext?>(null)
    private var append: (() -> Unit)? = null
    private var editQuery: ((String) -> Unit)? = null
    private var pendingInitialId: Long? = null
    val viewer = mutableViewer.asStateFlow()
    private fun sessionKey(session: NativeSession) = "${session.identity.id}:${session.identity.revision}:${session.generation}"
    @Synchronized fun requestVersion(session: NativeSession): Long {
        val key = sessionKey(session)
        if (cacheSession != key) {
            cacheSession = key; clock = 0; versions.clear(); pendingWrites.clear(); mutablePosts.value = emptyMap()
        }
        return clock
    }
    @Synchronized fun current(session: NativeSession, fallback: ApiPost): ApiPost =
        if (cacheSession == sessionKey(session)) mutablePosts.value[fallback.id] ?: fallback else fallback

    /** A read that began before a local write cannot overwrite its optimistic or committed result. */
    @Synchronized fun acceptRemote(session: NativeSession, posts: List<ApiPost>, startedAt: Long) {
        if (cacheSession != sessionKey(session)) return
        val accepted = posts.filter { it.id !in pendingWrites && (versions[it.id] ?: 0) <= startedAt }.map { incoming ->
            val current = mutablePosts.value[incoming.id]
            if (!incoming.favoriteStateKnown && current?.favoriteStateKnown == true) incoming.copy(favorited = current.favorited, favoriteStateKnown = true) else incoming
        }.associateBy { it.id }
        if (accepted.isNotEmpty()) mutablePosts.value = mutablePosts.value + accepted
    }
    @Synchronized fun beginWrite(session: NativeSession, id: Long) {
        requestVersion(session)
        pendingWrites += id
        versions[id] = ++clock
    }
    @Synchronized fun endWrite(session: NativeSession, id: Long) {
        if (cacheSession != sessionKey(session)) return
        pendingWrites -= id
        // Reads begun inside the pending window remain stale after the write finishes.
        versions[id] = ++clock
    }
    @Synchronized fun change(session: NativeSession, fallback: ApiPost, transform: (ApiPost) -> ApiPost): ApiPost {
        requestVersion(session)
        val next = transform(current(session, fallback))
        versions[next.id] = ++clock
        mutablePosts.value = mutablePosts.value + (next.id to next)
        return next
    }
    fun openViewer(sourceId: String, session: NativeSession, query: String, posts: List<ApiPost>, id: Long,
        load: CatalogLoad, onChangeQuery: ((String) -> Unit)? = null, append: () -> Unit) {
        this.append = append
        editQuery = onChangeQuery
        pendingInitialId = id
        mutableViewer.value = ViewerContext(sourceId, session.identity.id, session.identity.revision, session.generation,
            query, posts, id, load, canEditQuery = onChangeQuery != null)
        logViewer("viewer.opened")
    }
    fun claimViewer(session: NativeSession?, id: Long, restoredSource: String?): ViewerContext? {
        val current = mutableViewer.value ?: return null
        if (!current.matches(session) ||
            current.posts.none { it.id == id } || pendingInitialId != id && restoredSource != current.sourceId) return null
        pendingInitialId = null
        return current
    }
    fun updateCatalog(sourceId: String, session: NativeSession?, query: String?, posts: List<ApiPost>, load: CatalogLoad) {
        val current = mutableViewer.value?.takeIf { it.sourceId == sourceId } ?: return
        if (!current.matches(session) || current.query != query) clearViewer()
        else mutableViewer.value = current.copy(posts = posts, load = load)
    }
    fun changeViewerQuery(origin: ViewerContext, session: NativeSession?, query: String): Boolean {
        val current = mutableViewer.value
        val change = editQuery
        if (current == null || change == null || current.sourceId != origin.sourceId || current.query != origin.query ||
            !origin.matches(session) || !current.matches(session)) {
            logViewer("viewer.query.rejected")
            return false
        }
        logViewer("viewer.query.changed")
        change(query)
        return true
    }
    fun requestNext() {
        val current = mutableViewer.value ?: return
        if (!current.load.loading && !current.load.exhausted) append?.invoke()
    }
    fun release(sourceId: String) {
        if (mutableViewer.value?.sourceId == sourceId) { logViewer("viewer.released"); clearViewer() }
        else logViewer("viewer.release.ignored")
    }
    fun clearViewer() {
        if (mutableViewer.value != null) logViewer("viewer.invalidated")
        append = null; editQuery = null; pendingInitialId = null; mutableViewer.value = null
    }
    private fun logViewer(event: String) {
        val current = mutableViewer.value
        AppLog.record(DiagnosticLevel.DEBUG, "Posts", event, mapOf(
            "source" to JsonPrimitive(current?.sourceId), "generation" to JsonPrimitive(current?.generation),
            "editable" to JsonPrimitive(current?.canEditQuery == true)))
    }
}
class ApiRequestException(val failure: ApiFailure) : Exception(failure.kind.name)
