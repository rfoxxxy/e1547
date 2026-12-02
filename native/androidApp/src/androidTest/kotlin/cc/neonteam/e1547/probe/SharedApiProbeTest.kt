package cc.neonteam.e1547.probe

import androidx.test.ext.junit.runners.AndroidJUnit4
import e1547.api.ApiClient
import e1547.api.ApiErrorKind
import e1547.api.PostResponse
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

@RunWith(AndroidJUnit4::class)
class SharedApiProbeTest {
    @Test
    fun androidTransportMapsNullableFieldsAndKeepsEqualResolutionAlternatives() {
        val payload = """
            {"id":42,"rating":"s","tags":{"general":["test"]},
              "stats":{"score":{"total":0},"fav_count":0},"uploader_id":1,"pools":[],"flags":{"deleted":false},
              "files":{"meta":{"ext":"webm","size":1024,"has_sample":false},
                "original":{"url":"https://media.example/original.webm","width":640,"height":360},
                "preview":{"jpg":null},
                "video":{"has":true,"variants":{
                  "mp4":{"url":"https://media.example/variant.mp4","codec":"h264","width":640,"height":360},
                  "webm":{"url":"https://media.example/variant.webm","codec":"vp9","width":640,"height":360}
                }}}}
        """.trimIndent().toByteArray()
        LoopbackServer { ProbeResponse(payload) }.use { server ->
            val client = ApiClient(server.baseUrl, "e1547-native/0.1 Android P0 probe")
            try {
                val result = fetch(client)
                assertNull(result.error)
                val post = requireNotNull(result.post)
                assertEquals(42L, post.id)
                assertNull(post.previewUrl)
                assertEquals(3, post.mediaVariants.size)
                assertEquals(listOf("original", "variant", "variant"), post.mediaVariants.map { it.role })
                assertEquals(setOf("webm", "mp4"), post.mediaVariants.map { it.container }.toSet())
                val request = server.takeRequest()
                assertEquals("/posts/42.json?v2=true&mode=extended", request.path)
                assertEquals("e1547-native/0.1 Android P0 probe", request.headers["user-agent"])
            } finally {
                client.close()
            }
        }
    }

    @Test
    fun androidTransportReturnsTypedHttpError() {
        LoopbackServer { ProbeResponse("{}".toByteArray(), status = "403 Forbidden") }.use { server ->
            val client = ApiClient(server.baseUrl, "e1547-native/0.1 Android P0 probe")
            try {
                val result = fetch(client)
                assertNull(result.post)
                assertEquals(ApiErrorKind.FORBIDDEN, result.error?.kind)
                assertEquals(403, result.error?.statusCode)
            } finally {
                client.close()
            }
        }
    }

    @Test
    fun cancellationCompletesWithTypedError() {
        val releaseResponse = CountDownLatch(1)
        LoopbackServer {
            check(releaseResponse.await(10, TimeUnit.SECONDS))
            ProbeResponse("{\"post\":{\"id\":42}}".toByteArray())
        }.use { server ->
            val client = ApiClient(server.baseUrl, "e1547-native/0.1 Android P0 probe")
            val result = AtomicReference<PostResponse>()
            val finished = CountDownLatch(1)
            try {
                val call = client.fetchPost(42) {
                    result.set(it)
                    finished.countDown()
                }
                server.takeRequest()
                call.cancel()
                assertTrue("Cancellation did not complete", finished.await(10, TimeUnit.SECONDS))
                assertEquals(ApiErrorKind.CANCELLED, result.get().error?.kind)
                assertNull(result.get().post)
            } finally {
                releaseResponse.countDown()
                client.close()
            }
        }
    }

    @Test
    fun closingClientSuppressesInFlightDelivery() {
        val releaseResponse = CountDownLatch(1)
        LoopbackServer {
            check(releaseResponse.await(10, TimeUnit.SECONDS))
            ProbeResponse("{\"post\":{\"id\":42}}".toByteArray())
        }.use { server ->
            val client = ApiClient(server.baseUrl, "e1547-native/0.1 Android P0 probe")
            val delivered = CountDownLatch(1)
            try {
                client.fetchPost(42) { delivered.countDown() }
                server.takeRequest()
                client.close()
                releaseResponse.countDown()
                assertFalse("A disposed client delivered a callback", delivered.await(500, TimeUnit.MILLISECONDS))
            } finally {
                releaseResponse.countDown()
                client.close()
            }
        }
    }

    private fun fetch(client: ApiClient): PostResponse {
        val result = AtomicReference<PostResponse>()
        val finished = CountDownLatch(1)
        client.fetchPost(42) {
            result.set(it)
            finished.countDown()
        }
        assertTrue("Shared API did not complete", finished.await(10, TimeUnit.SECONDS))
        return requireNotNull(result.get())
    }
}
