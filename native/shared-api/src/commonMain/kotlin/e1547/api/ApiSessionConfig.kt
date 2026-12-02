package e1547.api

import io.ktor.http.URLBuilder
import io.ktor.http.URLProtocol
import kotlin.io.encoding.Base64

/** Immutable context. Native apps own secure persistence and session replacement.
 * Not a data class: generated toString must not expose credentials. */
public class ApiSessionConfig(
    baseUrl: String,
    userAgent: String,
    public val username: String?,
    public val apiKey: String?,
    public val cookie: String?,
    headers: Map<String, String>,
) {
    public val baseUrl: String = baseUrl.trim().trimEnd('/')
    public val headers: Map<String, String> = headers.toMap()
    public val userAgent: String = headers.entries.firstOrNull { it.key.equals("User-Agent", true) }?.value ?: userAgent
    internal val requestCookie: String? = mergeCookies(
        headers.entries.firstOrNull { it.key.equals("Cookie", true) }?.value, cookie,
    )

    internal val validationFailure: ApiFailure? = try {
        // Url.build() supplies localhost for relative inputs; validate the explicit origin first.
        require(Regex("^https?://[^/?#\\s]+(?:/[^?#\\s]*)?$", RegexOption.IGNORE_CASE).matches(this.baseUrl)) {
            "Expected an explicit HTTP(S) origin without query or fragment"
        }
        val builder = URLBuilder(this.baseUrl)
        require(builder.host.isNotBlank()) { "Expected an explicit host" }
        val url = builder.build()
        require(url.protocol == URLProtocol.HTTPS || url.protocol == URLProtocol.HTTP) { "Expected an HTTP(S) host" }
        require(url.host.isNotEmpty() && url.user == null && url.password == null) { "Invalid API host" }
        require(url.fragment.isEmpty() && url.parameters.isEmpty()) { "API host cannot contain query or fragment" }
        require(username == null || !username.contains(':')) { "Invalid username" }
        require((username == null) == (apiKey == null)) { "Username and API key must be provided together" }
        require(this.userAgent.isNotBlank() && this.userAgent.none { it == '\r' || it == '\n' }) { "Invalid user agent" }
        require(cookie?.none { it == '\r' || it == '\n' } != false) { "Invalid cookie" }
        headers.forEach { (name, value) ->
            require(name.isNotBlank() && name.all { it.code < 128 && (it.isLetterOrDigit() || it in "!#$%&'*+-.^_`|~") }) { "Invalid header name" }
            require(value.none { it == '\r' || it == '\n' }) { "Invalid header value" }
            require(name.lowercase() !in setOf("host", "content-length", "connection", "transfer-encoding")) { "Transport-owned header" }
        }
        null
    } catch (error: Exception) {
        ApiFailure(ApiErrorKind.VALIDATION, message = "Invalid API session configuration")
    }

    /** Re-evaluate for every redirect in native media transports; only this origin receives secrets. */
    public fun headersForUrl(url: String): Map<String, String> {
        if (validationFailure != null) return emptyMap()
        val agent = mapOf("User-Agent" to userAgent)
        val target = try {
            if (!url.startsWith("https://", true) && !url.startsWith("http://", true)) return emptyMap()
            val builder = URLBuilder(url)
            if (builder.host.isBlank() || builder.user != null || builder.password != null) return emptyMap()
            builder.build()
        } catch (error: Exception) { return emptyMap() }
        val origin = URLBuilder(baseUrl).build()
        if (target.protocol != origin.protocol || !target.host.equals(origin.host, true) || target.port != origin.port) return agent
        val result = headers.filterKeys { !it.equals("Authorization", true) && !it.equals("Cookie", true) && !it.equals("User-Agent", true) }.toMutableMap()
        result["User-Agent"] = userAgent
        val explicit = if (username != null && apiKey != null) "Basic " + Base64.encode("$username:$apiKey".encodeToByteArray())
            else headers.entries.lastOrNull { it.key.equals("Authorization", true) }?.value
        explicit?.let { result["Authorization"] = it }
        requestCookie?.let { result["Cookie"] = it }
        return result.toMap()
    }
}

private fun mergeCookies(original: String?, updated: String?): String? {
    val pairs = linkedMapOf<String, String>()
    listOfNotNull(original, updated).forEach { source ->
        source.split(';').forEach { entry ->
            val split = entry.indexOf('=')
            if (split > 0) pairs[entry.substring(0, split).trim()] = entry.substring(split + 1).trim()
        }
    }
    return pairs.entries.joinToString("; ") { "${it.key}=${it.value}" }.takeIf { it.isNotBlank() }
}
