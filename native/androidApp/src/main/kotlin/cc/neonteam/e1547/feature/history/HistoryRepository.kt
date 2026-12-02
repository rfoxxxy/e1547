package cc.neonteam.e1547.feature.history

import android.net.Uri
import androidx.paging.Pager
import androidx.paging.PagingConfig
import cc.neonteam.e1547.core.logs.AppLog
import cc.neonteam.e1547.core.storage.*
import e1547.api.ApiPost
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

@Singleton
class HistoryRepository @Inject constructor(private val database: AppDatabase) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val trims = mutableMapOf<String, Job>()
    fun observe(id: String) = database.history().observe(id)
    @OptIn(ExperimentalCoroutinesApi::class)
    fun pages(id: String, filter: HistoryFilter) = database.invalidationTracker.createFlow("history").flatMapLatest {
        Pager(PagingConfig(pageSize = HistoryPagingSource.PAGE_SIZE, initialLoadSize = HistoryPagingSource.PAGE_SIZE,
            prefetchDistance = 20, enablePlaceholders = false)) { HistoryPagingSource(database.history(), id, filter) }.flow
    }
    suspend fun description(id: String, row: Long) = database.history().description(id, row)
    suspend fun delete(id: String, rows: List<Long>) = database.history().delete(id, rows)
    suspend fun clear(id: String) = database.history().clear(id)
    fun record(identity: IdentitySummary, path: String, category: String, type: String, title: String? = null,
        subtitle: String? = null, thumbnails: List<String> = emptyList()) {
        scope.launch {
            try {
                database.history().record(HistoryRecord(identityId = identity.id, visitedAt = System.currentTimeMillis(),
                    link = identity.host.trimEnd('/') + path, category = category, type = type, title = title,
                    subtitle = subtitle, thumbnails = Json.encodeToString(thumbnails)))
                scheduleTrim(identity.id)
            } catch (error: Exception) { if (error is CancellationException) throw error; AppLog.failure("history_record", "STORAGE") }
        }
    }
    fun post(identity: IdentitySummary, post: ApiPost) = record(identity, "/posts/${post.id}", "ITEMS", "POSTS",
        null, post.description.ifBlank { null }, listOfNotNull(post.sampleUrl ?: post.previewUrl))
    fun search(identity: IdentitySummary, expression: String, posts: List<ApiPost>) = record(identity,
        "/posts?tags=${Uri.encode(expression)}", "SEARCHES", "POSTS", thumbnails = posts.mapNotNull { it.sampleUrl ?: it.previewUrl }.take(4))
    private suspend fun scheduleTrim(id: String) {
        if (database.identities().preferences(id)?.trimHistory != true) return
        synchronized(trims) {
            if (trims[id]?.isActive == true) return
            trims[id] = scope.launch {
                delay(60_000)
                try {
                    if (database.identities().preferences(id)?.trimHistory == true) database.history().trim(id, System.currentTimeMillis() - 90L * 86_400_000)
                } finally { synchronized(trims) { trims.remove(id) } }
            }
        }
    }
}
