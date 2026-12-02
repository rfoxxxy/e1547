package e1547.api

import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.*
import io.ktor.http.*
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.runTest
import kotlin.test.*
import kotlin.io.encoding.Base64

class SessionContractTest {
    private fun config(username: String? = null, key: String? = null, headers: Map<String, String> = emptyMap()) =
        ApiSessionConfig("https://api.test", "e1547-test", username, key, "cf_clearance=fixture", headers)

    @Test fun mediaHeadersAreReevaluatedForOriginPortAndScheme() {
        val configuration = config("fox", "key", mapOf("Cookie" to "session=custom", "X-Private-Key" to "secret"))
        val local = configuration.headersForUrl("https://API.test:443/data/sample.mp4")
        assertEquals("secret", local["X-Private-Key"])
        assertEquals("session=custom; cf_clearance=fixture", local["Cookie"])
        assertTrue(local["Authorization"].orEmpty().startsWith("Basic "))
        for (url in listOf("https://cdn.test/file.jpg", "https://api.test:8443/file.jpg", "http://api.test/file.jpg")) {
            assertEquals(mapOf("User-Agent" to "e1547-test"), configuration.headersForUrl(url))
        }
        for (url in listOf("file:///private/file", "/relative.jpg", "https://user:key@api.test/file.jpg")) {
            assertEquals(emptyMap(), configuration.headersForUrl(url))
        }
    }

    @Test fun authenticatedContextUsesUtf8BasicAndAccountDecoder() = runTest {
        val client = ApiClient(HttpClient(MockEngine { request ->
            assertEquals("/users/test%20name.json", request.url.encodedPath)
            assertEquals("Basic " + Base64.encode("fox:clé".encodeToByteArray()), request.headers[HttpHeaders.Authorization])
            assertEquals(1, request.headers.getAll(HttpHeaders.Authorization)?.size)
            assertEquals("cf_clearance=fixture", request.headers[HttpHeaders.Cookie])
            assertEquals("custom-agent", request.headers[HttpHeaders.UserAgent])
            assertEquals("fixture", request.headers["X-Client"])
            respond("""{"id":10,"name":"fox","avatar_id":null,"blacklisted_tags":"gore\nyoung -rating:s","per_page":75,"level":20,"level_string":"Member"}""")
        }), config("fox", "clé", mapOf("Authorization" to "replaced", "User-Agent" to "custom-agent", "X-Client" to "fixture")), coroutineContext)
        try {
            val response = CompletableDeferred<AccountResponse>()
            client.fetchAccount("test name") { response.complete(it) }
            val account = assertNotNull(response.await().account)
            assertEquals(10, account.id)
            assertNull(account.avatarId)
            assertFalse(account.hasCroppedAvatar)
            assertEquals("gore\nyoung -rating:s", account.blacklistedTags)
            assertEquals(75, account.perPage)
        } finally { client.close() }
    }

    @Test fun anonymousStatusUsesHeadWithoutCredentials() = runTest {
        val client = ApiClient(HttpClient(MockEngine { request ->
            assertEquals(HttpMethod.Head, request.method)
            assertEquals("/posts.json", request.url.encodedPath)
            assertEquals("1", request.url.parameters["limit"])
            assertNull(request.headers[HttpHeaders.Authorization])
            assertNull(request.headers[HttpHeaders.Cookie])
            respond("", HttpStatusCode.NoContent)
        }), ApiSessionConfig("https://api.test", "guest", null, null, null, emptyMap()), coroutineContext)
        try {
            val result = CompletableDeferred<StatusResponse>()
            client.checkStatus { result.complete(it) }
            assertEquals(204, result.await().statusCode)
        } finally { client.close() }
    }

    @Test fun errorsDistinguishCredentialsForbiddenChallengeAndRateLimit() = runTest {
        data class Case(val code: Int, val headers: Headers, val body: String, val kind: ApiErrorKind)
        val cases = listOf(
            Case(401, Headers.Empty, "secret", ApiErrorKind.AUTHENTICATION),
            Case(403, headersOf("Server", "cloudflare"), "Forbidden", ApiErrorKind.FORBIDDEN),
            Case(403, headersOf("cf-mitigated", "challenge"), "secret", ApiErrorKind.CHALLENGE),
            Case(503, headersOf("Server", "cloudflare"), "<html>challenge-platform</html>", ApiErrorKind.CHALLENGE),
            Case(503, Headers.Empty, "<html>challenge-platform</html>", ApiErrorKind.HTTP),
            Case(422, Headers.Empty, "private input", ApiErrorKind.VALIDATION),
            Case(429, headersOf("Retry-After", "12"), "secret", ApiErrorKind.RATE_LIMITED),
        )
        for (case in cases) {
            val client = ApiClient(HttpClient(MockEngine { respond(case.body, HttpStatusCode.fromValue(case.code), case.headers) }), config(), coroutineContext)
            try {
                val result = CompletableDeferred<StatusResponse>()
                client.checkStatus { result.complete(it) }
                val error = assertNotNull(result.await().error)
                assertEquals(case.kind, error.kind)
                assertEquals(case.code, error.statusCode)
                assertFalse(error.message.contains("secret") || error.message.contains("private input"))
                if (case.code == 429) assertEquals(12, error.retryAfterSeconds)
            } finally { client.close() }
        }
    }

    @Test fun redirectCannotForwardSecretsToAnotherOrigin() = runTest {
        var count = 0
        val client = ApiClient(HttpClient(MockEngine { request ->
            count++
            assertEquals("api.test", request.url.host)
            respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "https://other.test/users/fox.json"))
        }) { configureApiClient() }, config("fox", "key"), coroutineContext)
        try {
            val response = CompletableDeferred<AccountResponse>()
            client.fetchAccount("fox") { response.complete(it) }
            assertEquals(302, response.await().error?.statusCode)
            assertEquals(1, count)
        } finally { client.close() }
    }

    @Test fun invalidContextIsTypedFailureAndNeverStartsTransport() = runTest {
        val invalid = listOf(
            *listOf("", "api.test", "/relative", "https://api.test?", "https://api.test#", "https://:443", "https://\\relative").map {
                ApiSessionConfig(it, "test", "fox", "key", "private=fixture", emptyMap())
            }.toTypedArray(),
            ApiSessionConfig("https://user:key@api.test", "test", null, null, null, emptyMap()),
            ApiSessionConfig("https://api.test?leak=key", "test", null, null, null, emptyMap()),
            ApiSessionConfig("https://api.test", "test", "fox", null, null, emptyMap()),
            ApiSessionConfig("https://api.test", "test", null, null, null, mapOf("Host" to "other.test")),
            ApiSessionConfig("https://api.test", "test", null, null, "bad\r\nHeader: value", emptyMap()),
        )
        for (configuration in invalid) {
            val client = ApiClient(HttpClient(MockEngine { fail("Invalid context reached HTTP") }), configuration, coroutineContext)
            try {
                var result: StatusResponse? = null
                client.checkStatus { result = it }
                assertEquals(ApiErrorKind.VALIDATION, result?.error?.kind)
            } finally { client.close() }
        }
    }

    @Test fun jsonMarkerDoesNotMasqueradeAsCloudflareHtml() = runTest {
        val client = ApiClient(HttpClient(MockEngine {
            respond("""{"id":42,"name":"reader","blacklisted_tags":"cf-chl challenge-platform"}""",
                headers = headersOf("Server" to listOf("cloudflare"), "Content-Type" to listOf("application/json")))
        }), config(), coroutineContext)
        try {
            val result = CompletableDeferred<AccountResponse>()
            client.fetchAccount("reader") { result.complete(it) }
            val response = result.await()
            assertNull(response.error)
            assertEquals("cf-chl challenge-platform", response.account?.blacklistedTags)
        } finally { client.close() }
    }

    @Test fun challengeCookiesMergeWithoutRemovingCustomCookies() = runTest {
        val client = ApiClient(HttpClient(MockEngine { request ->
            assertEquals("session=custom; cf_clearance=fixture", request.headers[HttpHeaders.Cookie])
            assertEquals(1, request.headers.getAll(HttpHeaders.Cookie)?.size)
            respond("", HttpStatusCode.NoContent)
        }), config(headers = mapOf("Cookie" to "session=custom; cf_clearance=old")), coroutineContext)
        try {
            val result = CompletableDeferred<StatusResponse>()
            client.checkStatus { result.complete(it) }
            assertNull(result.await().error)
        } finally { client.close() }
    }
}
