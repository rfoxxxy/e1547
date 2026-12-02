package cc.neonteam.e1547.core.media

import android.content.Context
import cc.neonteam.e1547.core.api.NativeSession
import coil3.network.NetworkHeaders
import coil3.network.httpHeaders
import coil3.request.ImageRequest
import coil3.size.Scale
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient

object MediaHttp {
    /** Auth is scoped to the initial request origin, including across native image/video redirects. */
    val client: OkHttpClient by lazy {
        OkHttpClient.Builder().addNetworkInterceptor { chain ->
            val original = chain.call().request()
            var request = chain.request()
            if (!sameOrigin(original.url, request.url)) {
                val publicHeaders = setOf("accept", "accept-encoding", "user-agent", "range", "if-range")
                request = request.newBuilder().apply {
                    original.headers.names().filterNot { it.lowercase() in publicHeaders }.forEach(::removeHeader)
                }.build()
            }
            chain.proceed(request)
        }.addNetworkInterceptor(ImageProgress.interceptor).build()
    }
    private fun sameOrigin(first: HttpUrl, second: HttpUrl) = first.scheme == second.scheme && first.host == second.host && first.port == second.port
}

fun remoteMediaUrl(value: String?): String? = value?.takeIf {
    val parsed = it.toHttpUrlOrNull()
    parsed != null && parsed.username.isEmpty() && parsed.password.isEmpty()
}

/** The cache key of [url] for this identity; another request can show that cached image as its placeholder. */
fun mediaCacheKey(session: NativeSession, url: String?): String? =
    remoteMediaUrl(url)?.let { "${session.identity.id}:${session.identity.host}:${session.identity.revision}:$it" }

fun imageRequest(context: Context, session: NativeSession, url: String?, width: Int? = null, fill: Boolean = false): ImageRequest {
    val remoteUrl = remoteMediaUrl(url)
    val builder = ImageRequest.Builder(context).data(remoteUrl)
    if (remoteUrl != null) {
        val key = checkNotNull(mediaCacheKey(session, remoteUrl))
        builder.memoryCacheKey(key).diskCacheKey(key)
        val headers = NetworkHeaders.Builder()
        session.config.headersForUrl(remoteUrl).forEach { (name, value) -> headers.set(name, value) }
        builder.httpHeaders(headers.build())
    }
    if (width != null && width > 0) builder.size(width).scale(if (fill) Scale.FILL else Scale.FIT)
    return builder.build()
}
