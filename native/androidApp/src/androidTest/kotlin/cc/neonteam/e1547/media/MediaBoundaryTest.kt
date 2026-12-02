package cc.neonteam.e1547.media

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import cc.neonteam.e1547.E1547Application
import cc.neonteam.e1547.core.media.CacheService
import cc.neonteam.e1547.core.media.MediaHttp
import cc.neonteam.e1547.core.media.remoteMediaUrl
import cc.neonteam.e1547.probe.LoopbackServer
import cc.neonteam.e1547.probe.ProbeResponse
import coil3.request.ImageRequest
import coil3.request.SuccessResult
import java.io.File
import java.util.UUID
import kotlinx.coroutines.runBlocking
import okhttp3.Request
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class MediaBoundaryTest {
    @Test fun crossOriginRedirectDropsAllScopedCredentialsIncludingCustomHeaders() {
        LoopbackServer { ProbeResponse("ok".toByteArray(), "text/plain") }.use { destination ->
            LoopbackServer { ProbeResponse(ByteArray(0), "text/plain", "302 Found", mapOf("Location" to "${destination.baseUrl}/media")) }.use { origin ->
                val request = Request.Builder().url("${origin.baseUrl}/redirect")
                    .header("Authorization", "Basic fixture").header("Cookie", "cf_clearance=fixture")
                    .header("X-Custom-Secret", "fixture").header("User-Agent", "fixture-UA").header("Range", "bytes=0-10").build()
                MediaHttp.client.newCall(request).execute().use { assertEquals(200, it.code) }
                assertEquals("Basic fixture", origin.takeRequest().headers["authorization"])
                val next = destination.takeRequest()
                assertNull(next.headers["authorization"])
                assertNull(next.headers["cookie"])
                assertNull(next.headers["x-custom-secret"])
                assertEquals("fixture-UA", next.headers["user-agent"])
                assertEquals("bytes=0-10", next.headers["range"])
            }
        }
    }
    @Test fun remoteMediaCannotReadDeviceFilesOrEmbeddedCredentials() {
        assertNull(remoteMediaUrl("file:///data/private.jpg"))
        assertNull(remoteMediaUrl("content://media/external/images/1"))
        assertNull(remoteMediaUrl("https://user:secret@example.com/image.jpg"))
        assertEquals("https://example.com/image.jpg", remoteMediaUrl("https://example.com/image.jpg"))
    }
    @Test fun cacheMeasureClearAndRefillPreserveDurableFiles() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val bytes = context.assets.open("media/sample.jpg").use { it.readBytes() }
        val durable = File(context.filesDir, "durable-${UUID.randomUUID()}.txt").apply { writeText("keep") }
        val loader = (context as E1547Application).newImageLoader(context)
        try {
            LoopbackServer { ProbeResponse(bytes, "image/jpeg", headers = mapOf("Cache-Control" to "max-age=3600")) }.use { server ->
                val service = CacheService(loader)
                val request = ImageRequest.Builder(context).data("${server.baseUrl}/sample.jpg").build()
                assertTrue(loader.execute(request) is SuccessResult)
                service.measure()
                assertTrue(requireNotNull(service.state.value.bytes) > 0)
                service.clear()
                assertFalse(service.state.value.failed)
                assertEquals(loader.diskCache?.size ?: 0L, service.state.value.bytes)
                assertEquals("keep", durable.readText())
                assertTrue(loader.execute(request) is SuccessResult)
                service.measure()
                assertTrue(requireNotNull(service.state.value.bytes) > 0)
                assertEquals("keep", durable.readText())
            }
        } finally { loader.shutdown(); durable.delete() }
    }
}
