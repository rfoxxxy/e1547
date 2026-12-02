package cc.neonteam.e1547.feature.posts

import androidx.paging.PagingSource
import androidx.paging.PagingState
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.api.NativeSession
import cc.neonteam.e1547.core.api.awaitPosts
import cc.neonteam.e1547.core.api.awaitFavorites
import cc.neonteam.e1547.core.api.awaitPool
import e1547.api.PostsResponse
import e1547.api.ApiPost
import kotlinx.coroutines.CancellationException

class PostPagingSource(
    private val session: NativeSession,
    private val sessions: ApiSessionProvider,
    private val query: String,
    private val limit: Int,
    private val onPage: (Int, List<ApiPost>) -> Unit,
    private val onLoad: (CatalogLoad) -> Unit = {},
    private val repository: PostsRepository? = null,
    private val favoriteOrder: Boolean = false,
    private val orderedPoolId: Long? = null,
    private val timelineGroups: List<List<String>>? = null,
    /** Called once the first page settled, with whether it failed. */
    private val onFirstPage: (failed: Boolean) -> Unit = {},
) : PagingSource<Int, ApiPost>() {
    private val seen = mutableSetOf<Long>()
    private var emptyTimelineGroups = 0
    private var poolIds: List<Long>? = null
    override suspend fun load(params: LoadParams<Int>): LoadResult<Int, ApiPost> {
        val page = params.key ?: 1
        onLoad(CatalogLoad(loading = true))
        return try {
            val version = repository?.requestVersion(session) ?: 0L
            val response = when {
                timelineGroups != null -> {
                    if (timelineGroups.isEmpty()) PostsResponse(page = page)
                    else {
                        val group = (page - 1) % timelineGroups.size
                        if (group == 0) emptyTimelineGroups = 0
                        session.client.awaitPosts((page - 1) / timelineGroups.size + 1, limit,
                            mapOf("tags" to timelineGroups[group].joinToString(" ") { "~$it" }))
                    }
                }
                orderedPoolId != null -> poolPage(orderedPoolId, page)
                favoriteOrder -> session.client.awaitFavorites(page, limit)
                else -> session.client.awaitPosts(page, limit, mapOf("tags" to query))
            }
            if (!sessions.isCurrent(session)) throw CancellationException("Obsolete session")
            response.error?.let { throw ApiRequestException(it) }
            repository?.acceptRemote(session, response.posts, version)
            val unique = response.posts.filter { seen.add(it.id) }
            onPage(page, unique)
            if (timelineGroups != null && response.rawCount == 0) emptyTimelineGroups++
            val end = if (timelineGroups == null) response.rawCount == 0 else timelineGroups.isEmpty() ||
                page % timelineGroups.size == 0 && emptyTimelineGroups == timelineGroups.size
            onLoad(CatalogLoad(exhausted = end))
            if (page == 1) onFirstPage(false)
            // The reference continues after short pages. Only an empty RAW response ends paging.
            LoadResult.Page(unique, prevKey = null, nextKey = if (end) null else page + 1)
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            onLoad(CatalogLoad(error = (error as? ApiRequestException)?.failure))
            if (page == 1) onFirstPage(true)
            LoadResult.Error(error)
        }
    }
    private suspend fun poolPage(id: Long, page: Int): PostsResponse {
        if (poolIds == null) {
            val response = session.client.awaitPool(id)
            response.error?.let { return PostsResponse(page = page, error = it) }
            poolIds = response.pool?.postIds.orEmpty()
        }
        val slice = poolIds.orEmpty().drop((page - 1) * limit).take(limit)
        val table = mutableMapOf<Long, ApiPost>()
        // e621's documented server maximum, also used by the reference byIds loader.
        for (chunk in slice.chunked(320)) {
            val response = session.client.awaitPosts(1, chunk.size, mapOf("tags" to "id:${chunk.joinToString(",")}"))
            response.error?.let { return PostsResponse(page = page, error = it) }
            table.putAll(response.posts.associateBy { it.id })
        }
        return PostsResponse(slice.mapNotNull(table::get), page, rawCount = slice.size)
    }
    override fun getRefreshKey(state: PagingState<Int, ApiPost>): Int = 1
}
