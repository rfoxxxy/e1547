package cc.neonteam.e1547.core.media

import android.content.Context
import cc.neonteam.e1547.core.files.ShareCache
import coil3.ImageLoader
import coil3.SingletonImageLoader
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.withContext

enum class CacheOperation { IDLE, MEASURING, CLEARING }
data class CacheState(val bytes: Long? = null, val operation: CacheOperation = CacheOperation.IDLE, val failed: Boolean = false)

/** Only disposable media belongs here; durable records and user downloads are never traversed. */
@Singleton
class CacheService internal constructor(private val loader: ImageLoader, private val shares: ShareCache? = null) {
    @Inject constructor(@ApplicationContext context: Context, shares: ShareCache) : this(SingletonImageLoader.get(context), shares)
    private val lock = Mutex()
    private val mutable = MutableStateFlow(CacheState())
    val state = mutable.asStateFlow()

    suspend fun measure() = operate(clear = false)
    suspend fun clear() = operate(clear = true)
    private suspend fun operate(clear: Boolean) {
        if (!lock.tryLock()) return
        try {
            mutable.value = mutable.value.copy(operation = if (clear) CacheOperation.CLEARING else CacheOperation.MEASURING, failed = false)
            withContext(Dispatchers.IO) {
                if (clear) {
                    loader.memoryCache?.clear()
                    loader.diskCache?.clear()
                    shares?.clear()
                }
                // Read the actual remaining size: active requests can refill immediately.
                mutable.value = CacheState(bytes = size())
            }
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            val remaining = withContext(Dispatchers.IO) { runCatching { size() }.getOrNull() }
            mutable.value = CacheState(bytes = remaining, failed = true)
        } finally {
            if (mutable.value.operation != CacheOperation.IDLE) mutable.value = mutable.value.copy(operation = CacheOperation.IDLE)
            lock.unlock()
        }
    }
    private fun size() = (loader.diskCache?.size ?: 0L) + (shares?.size() ?: 0L)
}
