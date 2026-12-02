package e1547.api

import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.http.HttpStatusCode
import kotlinx.coroutines.*
import kotlinx.coroutines.test.runTest
import kotlin.test.*

class ApiClientTest {
    private val body = """{"id":1,"rating":"s","tags":{},"stats":{"score":{"total":0},"fav_count":0},"uploader_id":42,"flags":{"deleted":false},"pools":[],"files":{"meta":{"ext":"webm","size":1000,"duration":5.6,"has_sample":false},"original":{"url":null,"width":320,"height":240},"preview":{"jpg":null},"video":{"has":true,"original":{"url":"https://media.test/a.webm","codec":"vp9","width":320,"height":240,"fps":24},"variants":{"mp4":{"url":"https://media.test/a.mp4","codec":"avc1","width":320,"height":240,"fps":24}},"samples":{"small":{"url":"https://media.test/small.mp4","width":160,"height":120}}}}}"""

    @Test fun preservesNullsAndEqualResolutionVariants() = runTest {
        val engine = MockEngine { request ->
            assertEquals("/posts/1.json", request.url.encodedPath)
            assertEquals("true", request.url.parameters["v2"])
            assertEquals("extended", request.url.parameters["mode"])
            assertEquals("e1547-test", request.headers["User-Agent"])
            respond(body)
        }
        val client = ApiClient(HttpClient(engine), "https://api.test/", "e1547-test", coroutineContext)
        val result = CompletableDeferred<PostResponse>()
        try {
            client.fetchPost(1) { result.complete(it) }
            val response = result.await()
            assertNull(response.error)
            val post = assertNotNull(response.post)
            assertEquals(1L, post.id)
            assertNull(post.previewUrl)
            assertNull(post.fileUrl)
            assertEquals(listOf("webm", "mp4", "mp4"), post.mediaVariants.map { it.container })
            assertEquals(listOf("original", "variant", "sample"), post.mediaVariants.map { it.role })
            assertEquals(320, post.mediaVariants[1].width)
            assertEquals("avc1", post.mediaVariants[1].codec)
        } finally { client.close() }
    }

    @Test fun mapsHttpFailureWithoutLeakingServerBody() = runTest {
        val client = ApiClient(HttpClient(MockEngine { respond("private body", HttpStatusCode.Forbidden) }),
            "https://api.test", "test", coroutineContext)
        try {
            val result = CompletableDeferred<PostResponse>()
            client.fetchPost(2) { result.complete(it) }
            val error = assertNotNull(result.await().error)
            assertEquals(ApiErrorKind.FORBIDDEN, error.kind)
            assertEquals(403, error.statusCode)
            assertFalse(error.message.contains("private"))
        } finally { client.close() }
    }

    @Test fun mapsMalformedPayload() = runTest {
        val client = ApiClient(HttpClient(MockEngine { respond("<html>not JSON</html>") }),
            "https://api.test", "test", coroutineContext)
        try {
            val result = CompletableDeferred<PostResponse>()
            client.fetchPost(4) { result.complete(it) }
            assertEquals(ApiErrorKind.INVALID_RESPONSE, result.await().error?.kind)
        } finally { client.close() }
    }

    @Test fun cancellationReachesTransportAndCompletesOnce() = runTest {
        val started = CompletableDeferred<Unit>()
        val stopped = CompletableDeferred<Unit>()
        val engine = MockEngine {
            started.complete(Unit)
            try { awaitCancellation() } finally { stopped.complete(Unit) }
        }
        val client = ApiClient(HttpClient(engine), "https://api.test", "test", coroutineContext)
        try {
            val result = CompletableDeferred<PostResponse>()
            var deliveries = 0
            val call = client.fetchPost(3) { deliveries++; result.complete(it) }
            started.await()
            call.cancel()
            assertEquals(ApiErrorKind.CANCELLED, result.await().error?.kind)
            stopped.await()
            call.cancel()
            assertEquals(1, deliveries)
        } finally { client.close() }
    }

    @Test fun closeSuppressesPendingDelivery() = runTest {
        val started = CompletableDeferred<Unit>()
        val stopped = CompletableDeferred<Unit>()
        val client = ApiClient(HttpClient(MockEngine {
            started.complete(Unit)
            try { awaitCancellation() } finally { stopped.complete(Unit) }
        }), "https://api.test", "test", coroutineContext)
        var deliveries = 0
        client.fetchPost(3) { deliveries++ }
        started.await()
        client.close()
        stopped.await()
        yield()
        assertEquals(0, deliveries)
        var closed: PostResponse? = null
        client.fetchPost(1) { closed = it }
        assertEquals(ApiErrorKind.CLOSED, closed?.error?.kind)
    }
}
