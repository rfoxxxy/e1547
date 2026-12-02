package cc.neonteam.e1547.core.media

import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArraySet
import kotlin.math.min
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Interceptor
import okhttp3.ResponseBody
import okio.Buffer
import okio.BufferedSource
import okio.ForwardingSource
import okio.buffer

/**
 * Download progress of displayed images. Coil 3 has no progress callback, so the shared media
 * OkHttp client reports the bytes of any response whose original URL a screen is listening to.
 */
object ImageProgress {
    /** The determinate fraction, or null when the server did not announce a size. */
    fun fraction(read: Long, total: Long): Float? = if (total <= 0) null else (read.toDouble() / total).coerceIn(0.0, 1.0).toFloat()

    /** Where a fitted (contained, centred) image starts vertically inside its box. */
    fun fittedTop(boxWidth: Float, boxHeight: Float, contentWidth: Int, contentHeight: Int): Float {
        if (contentWidth <= 0 || contentHeight <= 0 || boxWidth <= 0f || boxHeight <= 0f) return 0f
        val scale = min(boxWidth / contentWidth, boxHeight / contentHeight)
        return ((boxHeight - contentHeight * scale) / 2).coerceAtLeast(0f)
    }

    private val listeners = ConcurrentHashMap<String, CopyOnWriteArraySet<(Float?) -> Unit>>()

    /** Listens to [url]'s next network download; the returned function stops listening. */
    fun listen(url: String, listener: (Float?) -> Unit): () -> Unit {
        val key = url.toHttpUrlOrNull()?.toString() ?: return {}
        listeners.computeIfAbsent(key) { CopyOnWriteArraySet() }.add(listener)
        return { listeners.computeIfPresent(key) { _, set -> set.remove(listener); set.takeIf { it.isNotEmpty() } } }
    }

    /**
     * A network interceptor counting every successful body. Listeners are looked up as bytes arrive:
     * the image request can reach the network before the screen's listener is registered.
     */
    val interceptor = Interceptor { chain ->
        val response = chain.proceed(chain.request())
        val key = chain.call().request().url.toString()
        val body = response.body
        if (body == null || !response.isSuccessful) response
        else response.newBuilder().body(ProgressResponseBody(body) { fraction -> listeners[key]?.forEach { it(fraction) } }).build()
    }
}

/** Reports each whole percent once (or once "loading" for an unknown size) while the body is read. */
class ProgressResponseBody(private val body: ResponseBody, private val onProgress: (Float?) -> Unit) : ResponseBody() {
    private val counted: BufferedSource by lazy {
        val total = body.contentLength()
        object : ForwardingSource(body.source()) {
            private var read = 0L
            private var step = Int.MIN_VALUE
            override fun read(sink: Buffer, byteCount: Long): Long {
                val count = super.read(sink, byteCount)
                if (count < 0) return count
                read += count
                val next = if (total > 0) (min(read, total) * 100 / total).toInt() else -1
                if (next != step) { step = next; onProgress(if (total > 0) next / 100f else null) }
                return count
            }
        }.buffer()
    }
    override fun contentType() = body.contentType()
    override fun contentLength() = body.contentLength()
    override fun source(): BufferedSource = counted
}
