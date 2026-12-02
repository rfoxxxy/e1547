package cc.neonteam.e1547.core.links

import java.net.URI
import java.net.URLDecoder

data class NativeLink(val type: String, val id: String? = null, val numericId: Long? = null, val query: Map<String, String>? = null)

object LinkParser {
    fun matchesIdentity(text: String, host: String): Boolean {
        val uri = runCatching { URI(text) }.getOrNull() ?: return false
        val base = runCatching { URI(host) }.getOrNull() ?: return false
        if (uri.rawUserInfo != null) return false
        if (uri.host == null) return uri.scheme == null
        if (!uri.host.equals(base.host, true)) return false
        fun port(value: URI, scheme: String?) = if (value.port >= 0) value.port else if (scheme == "http") 80 else 443
        val scheme = uri.scheme ?: base.scheme
        val publicUpgrade = base.host in setOf("e621.net", "e926.net") && base.scheme == "https" && scheme == "http" && port(base, base.scheme) == 443 && port(uri, scheme) == 80
        return publicUpgrade || scheme == base.scheme && port(uri, scheme) == port(base, base.scheme)
    }
    fun forIdentity(text: String, host: String): NativeLink? {
        if (!matchesIdentity(text, host)) return null
        val uri = URI(text)
        val basePath = URI(host).rawPath.orEmpty().trimEnd('/')
        val path = uri.rawPath.orEmpty()
        val relative = if (basePath.isNotEmpty() && path.startsWith("$basePath/")) {
            path.removePrefix(basePath) + (uri.rawQuery?.let { "?$it" } ?: "")
        } else text
        return parse(relative)
    }
    fun parse(text: String): NativeLink? {
        val uri = runCatching { URI(text) }.getOrNull() ?: return null
        val path = uri.path.orEmpty().trimEnd('/')
        val query = uri.rawQuery?.split('&')?.associate { entry ->
            fun decode(value: String) = URLDecoder.decode(value, Charsets.UTF_8.name())
            decode(entry.substringBefore('=')) to decode(entry.substringAfter('=', ""))
        }?.takeIf { it.isNotEmpty() }
        fun match(regex: String) = Regex(regex, RegexOption.IGNORE_CASE).matchEntire(path)
        fun numeric(type: String, regex: String, preserveQuery: Boolean = true): NativeLink? {
            val id = match(regex)?.groupValues?.get(1)?.toLongOrNull() ?: return null
            return NativeLink(type, numericId = id, query = query.takeIf { preserveQuery })
        }
        numeric("post", "/(?:posts|post/show|post/view|post/flag)/(\\d+)")?.let { return it }
        numeric("post", "/post/(?:show|view)/(\\d+)/[^/]+")?.let { return it }
        numeric("pool", "/(?:pools|pool/show)/(\\d+)")?.let { return it }
        numeric("topic", "/forum_topics/(\\d+)")?.let { return it }
        numeric("reply", "/forum_posts/(\\d+)", false)?.let { return it }
        numeric("comment", "/comments/(\\d+)")?.let { return it }
        match("/(?:users|user/show)/([^/]+)")?.let {
            val id = it.groupValues[1]
            return NativeLink("user", id = id.takeIf { it.toLongOrNull() == null }, numericId = id.toLongOrNull(), query = query)
        }
        if (path.equals("/wiki_pages/show_or_new", true)) return NativeLink("wiki", id = query?.get("title"), query = query)
        if (path.equals("/wiki_pages/search", true)) return NativeLink("wiki", query = query)
        match("/wiki_pages/([^/]+)")?.let {
            val id = it.groupValues[1]
            return NativeLink("wiki", id = id.takeIf { it.toLongOrNull() == null }, numericId = id.toLongOrNull())
        }
        val type = when (path.lowercase()) {
            "/posts", "/post" -> "post"
            "/pools", "/pool" -> "pool"
            "/user" -> "user"
            "/wiki_pages" -> "wiki"
            "/forum_topics" -> "topic"
            "/forum_posts" -> "reply"
            "/comments" -> "comment"
            else -> return null
        }
        return NativeLink(type, query = query)
    }
}
