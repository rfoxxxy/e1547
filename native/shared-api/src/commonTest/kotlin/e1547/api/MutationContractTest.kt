package e1547.api

import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.*
import io.ktor.client.request.HttpRequestData
import io.ktor.http.*
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.runTest
import kotlin.test.*

class MutationContractTest {
    private suspend fun fields(request: HttpRequestData): Map<String, String> {
        val boundary = assertNotNull(request.body.contentType?.parameter("boundary"))
        assertEquals("multipart", request.body.contentType?.contentType)
        return request.body.toByteArray().decodeToString().split("--$boundary").mapNotNull { part ->
            val divider = part.indexOf("\r\n\r\n")
            if (divider < 0) return@mapNotNull null
            val name = Regex("name=\"([^\"]+)\"").find(part.substring(0, divider))?.groupValues?.get(1) ?: return@mapNotNull null
            name to part.substring(divider + 4).removeSuffix("\r\n")
        }.toMap()
    }

    @Test fun postEditUsesMultipartPreservingNullClearAndDtext() = runTest {
        val expected = mapOf("post[tag_string_diff]" to "-old new", "post[source_diff]" to "-https://old.test\nhttps://new.test",
            "post[parent_id]" to "", "post[description]" to "[quote]\ntext \"unchanged\"\r\n[/quote]", "post[edit_reason]" to "fix tags")
        val client = ApiClient(HttpClient(MockEngine { request ->
            assertEquals(HttpMethod.Put, request.method)
            assertEquals("/posts/42.json", request.url.encodedPath)
            assertEquals(expected, fields(request))
            respond("", HttpStatusCode.NoContent)
        }), "https://api.test", "fixture", coroutineContext)
        try {
            val response = CompletableDeferred<StatusResponse>()
            client.editPost(42, expected.map { (key, value) -> ApiFormField(key, if (key == "post[parent_id]") null else value) }) { response.complete(it) }
            assertNull(response.await().error)
        } finally { client.close() }
    }

    @Test fun accountBlacklistIsNamedMultipartField() = runTest {
        val client = ApiClient(HttpClient(MockEngine { request ->
            assertEquals(HttpMethod.Put, request.method)
            assertEquals("/users/reader.json", request.url.encodedPath)
            assertEquals(mapOf("user[blacklisted_tags]" to "gore\nyoung -rating:s"), fields(request))
            respond("{}")
        }), "https://api.test", "fixture", coroutineContext)
        try {
            val response = CompletableDeferred<StatusResponse>()
            client.updateBlacklist("reader", "gore\nyoung -rating:s") { response.complete(it) }
            assertNull(response.await().error)
        } finally { client.close() }
    }

    @Test fun favoritesAndVotesPreserveMethodsAndQueryContracts() = runTest {
        val requests = mutableListOf<HttpRequestData>()
        val client = ApiClient(HttpClient(MockEngine { request -> requests += request; respond("{}") }), "https://api.test", "fixture", coroutineContext)
        try {
            suspend fun call(start: ((StatusResponse) -> Unit) -> ApiCall) {
                val response = CompletableDeferred<StatusResponse>(); start { response.complete(it) }; assertNull(response.await().error)
            }
            call { client.addFavorite(12, it) }
            call { client.removeFavorite(12, it) }
            call { client.votePost(12, -1, false, it) }
            assertEquals(listOf(HttpMethod.Post, HttpMethod.Delete, HttpMethod.Post), requests.map { it.method })
            assertEquals(listOf("/favorites.json", "/favorites/12.json", "/posts/12/votes.json"), requests.map { it.url.encodedPath })
            assertEquals("12", requests[0].url.parameters["post_id"])
            assertEquals("-1", requests[2].url.parameters["score"])
            assertEquals("false", requests[2].url.parameters["no_unvote"])
        } finally { client.close() }
    }

    @Test fun communityWritesPreserveCreateAndEditFields() = runTest {
        val captured = mutableListOf<Triple<String, HttpMethod, Map<String, String>>>()
        val client = ApiClient(HttpClient(MockEngine { request ->
            captured += Triple(request.url.encodedPath, request.method, fields(request))
            respond("", HttpStatusCode.NoContent)
        }), "https://api.test", "fixture", coroutineContext)
        try {
            suspend fun call(start: ((StatusResponse) -> Unit) -> ApiCall) {
                val response = CompletableDeferred<StatusResponse>(); start { response.complete(it) }; assertNull(response.await().error)
            }
            call { client.createComment(10, "comment\nbody", it) }
            call { client.updateComment(20, "edited", it) }
            call { client.createReply(30, "[quote]reply[/quote]", it) }
            call { client.updateReply(40, "updated", it) }
            assertEquals(listOf(
                Triple("/comments.json", HttpMethod.Post, mapOf("comment[post_id]" to "10", "comment[body]" to "comment\nbody")),
                Triple("/comments/20.json", HttpMethod.Patch, mapOf("comment[body]" to "edited")),
                Triple("/forum_posts.json", HttpMethod.Post, mapOf("forum_post[topic_id]" to "30", "forum_post[body]" to "[quote]reply[/quote]")),
                Triple("/forum_posts/40.json", HttpMethod.Patch, mapOf("forum_post[body]" to "updated")),
            ), captured)
        } finally { client.close() }
    }

    @Test fun commentVoteDecodesServerReconciliationValues() = runTest {
        val client = ApiClient(HttpClient(MockEngine { request ->
            assertEquals("/comments/20/votes.json", request.url.encodedPath)
            assertEquals("true", request.url.parameters["no_unvote"])
            respond("""{"score":6,"our_score":-1}""")
        }), "https://api.test", "fixture", coroutineContext)
        try {
            val result = CompletableDeferred<VoteResponse>()
            client.voteComment(20, -1, true) { result.complete(it) }
            assertEquals(ApiVote(6, -1), result.await().vote)
        } finally { client.close() }
    }

    @Test fun ticketRequires302AndDoesNotFollowRedirect() = runTest {
        for (code in listOf(302, 200, 422)) {
            var requests = 0
            val client = ApiClient(HttpClient(MockEngine { request ->
                requests++
                assertEquals("/tickets", request.url.encodedPath)
                assertEquals(HttpMethod.Post, request.method)
                assertEquals("post", request.url.parameters["ticket[qtype]"])
                assertEquals("123", request.url.parameters["ticket[disp_id]"])
                assertEquals("spam & detail", request.url.parameters["ticket[reason]"])
                assertEquals("6", request.url.parameters["ticket[report_reason]"])
                respond("", HttpStatusCode.fromValue(code), headersOf(HttpHeaders.Location, "https://external.test/"))
            }) { configureApiClient() }, "https://api.test", "fixture", coroutineContext)
            try {
                val result = CompletableDeferred<StatusResponse>()
                client.createTicket("post", 123, "spam & detail", 6) { result.complete(it) }
                val response = result.await()
                if (code == 302) { assertNull(response.error); assertEquals(302, response.statusCode) }
                else assertEquals(code, response.error?.statusCode)
                assertEquals(1, requests)
            } finally { client.close() }
        }
    }

    @Test fun deletionFlagParentIsSentOnlyForInferior() = runTest {
        val captured = mutableListOf<Parameters>()
        val client = ApiClient(HttpClient(MockEngine { request ->
            assertEquals("/post_flags.json", request.url.encodedPath)
            captured += request.url.parameters; respond("{}")
        }), "https://api.test", "fixture", coroutineContext)
        try {
            for (reason in listOf("inferior", "duplicate")) {
                val result = CompletableDeferred<StatusResponse>()
                client.createFlag(123, reason, 456) { result.complete(it) }
                assertNull(result.await().error)
            }
            assertEquals("456", captured[0]["post_flag[parent_id]"])
            assertNull(captured[1]["post_flag[parent_id]"])
            assertEquals("inferior", captured[0]["post_flag[reason_name]"])
        } finally { client.close() }
    }
}
