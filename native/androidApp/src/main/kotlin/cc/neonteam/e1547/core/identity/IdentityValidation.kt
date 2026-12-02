package cc.neonteam.e1547.core.identity

import java.net.URI
import java.util.Locale

object IdentityValidation {
    fun normalizeHost(input: String): String {
        val text = input.trim().let { if ("://" in it) it else "https://$it" }
        val uri = URI(text)
        val scheme = uri.scheme.lowercase(Locale.ROOT)
        require(scheme in setOf("https", "http") && !uri.host.isNullOrBlank() && uri.rawUserInfo == null)
        require(uri.rawQuery == null && uri.rawFragment == null)
        val port = if (uri.port == (if (scheme == "https") 443 else 80)) -1 else uri.port
        return URI(scheme, null, uri.host.lowercase(Locale.ROOT), port, uri.path.trimEnd('/'), null, null).toASCIIString()
    }
    fun headers(input: String): Map<String, String> {
        val reserved = setOf("host", "content-length", "connection", "transfer-encoding")
        val result = linkedMapOf<String, String>()
        input.lines().filter(String::isNotBlank).forEach { line ->
            val split = line.indexOf(':')
            require(split > 0)
            val name = line.substring(0, split).trim().lowercase(Locale.ROOT)
            val value = line.substring(split + 1).trim()
            require(name.matches(Regex("[!#$%&'*+.^_`|~0-9a-z-]+")) && name !in reserved)
            require(value.none { it == '\r' || it == '\n' || it.code < 32 && it != '\t' })
            require(result.put(name, value) == null)
        }
        return result
    }
    fun cloudflareCookies(raw: String?): String? = raw?.split(';')?.map(String::trim)?.filter {
        val name = it.substringBefore('=')
        '=' in it && !name.startsWith("cf_chl") && (name.startsWith("cf_") || name.startsWith("__cf"))
    }?.joinToString("; ")?.takeIf(String::isNotEmpty)

    fun withoutCloudflareCookies(raw: String): String = raw.split(';').map(String::trim).filter {
        val name = it.substringBefore('=')
        !name.startsWith("cf_") && !name.startsWith("__cf")
    }.joinToString("; ")
}
