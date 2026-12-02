package cc.neonteam.e1547.feature.follows

import cc.neonteam.e1547.core.storage.*
import e1547.api.ApiPost
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

@Singleton
class FollowRepository @Inject constructor(private val database: AppDatabase) {
    val dao = database.savedExpressions()
    fun observe(identityId: String) = dao.observe(identityId)
    suspend fun visit(identityId: String, expression: String, posts: List<ApiPost>) {
        currentCoroutineContext().ensureActive()
        // Retry a concurrent sync/visit CAS with the current watermark, never an older page's ID.
        while (true) {
            val current = dao.find(identityId, expression) ?: return
            if (dao.commit(current, FollowRules.merge(current, posts, System.currentTimeMillis(), visited = true))) return
            currentCoroutineContext().ensureActive()
        }
    }
    suspend fun read(identityId: String, expression: String) = visit(identityId, expression, emptyList())
}
