package e1547.api

import io.ktor.http.Headers

internal object ChallengeClassifier {
    fun failure(status: Int, headers: Headers, body: String): ApiFailure? {
        val isHtml = headers["Content-Type"]?.substringBefore(';')?.trim().equals("text/html", true) ||
            body.trimStart().let { it.startsWith("<!doctype html", true) || it.startsWith("<html", true) }
        val challenge = headers["cf-mitigated"].equals("challenge", ignoreCase = true) ||
            (isHtml && headers["Server"]?.contains("cloudflare", ignoreCase = true) == true &&
                listOf("challenge-platform", "cf-chl", "_cf_chl_opt").any { body.contains(it, ignoreCase = true) })
        if (challenge) return ApiFailure(ApiErrorKind.CHALLENGE, status, "Interactive verification required")
        if (status in 200..299) return null
        val kind = when (status) {
            401 -> ApiErrorKind.AUTHENTICATION
            403 -> ApiErrorKind.FORBIDDEN
            404 -> ApiErrorKind.NOT_FOUND
            422 -> ApiErrorKind.VALIDATION
            429 -> ApiErrorKind.RATE_LIMITED
            else -> ApiErrorKind.HTTP
        }
        return ApiFailure(kind, status, "HTTP request failed", headers["Retry-After"]?.toIntOrNull()?.coerceAtLeast(0))
    }
}
