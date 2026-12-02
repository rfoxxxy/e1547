package cc.neonteam.e1547.posts

import cc.neonteam.e1547.core.media.ImageProgress
import cc.neonteam.e1547.core.media.ProgressResponseBody
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ImageProgressTest {
    @Test fun aKnownSizeMapsToADeterminateFractionAndAnUnknownOneToNone() {
        assertEquals(0f, ImageProgress.fraction(0, 1000)!!, 0f)
        assertEquals(0.25f, ImageProgress.fraction(250, 1000)!!, 0f)
        assertEquals(1f, ImageProgress.fraction(1000, 1000)!!, 0f)
        assertEquals("A body longer than announced does not overshoot", 1f, ImageProgress.fraction(1200, 1000)!!, 0f)
        assertNull("No Content-Length means an indeterminate bar", ImageProgress.fraction(500, -1))
        assertNull(ImageProgress.fraction(0, 0))
    }

    @Test fun aDownloadReportsWholePercentStepsUpToCompletion() {
        val reports = mutableListOf<Float?>()
        // Network reads arrive in segments; a megabyte is ~120 of them.
        val bytes = ByteArray(1_000_000) { it.toByte() }
        val body = ProgressResponseBody(bytes.toResponseBody("image/png".toMediaType())) { reports += it }
        val sink = Buffer()
        body.source().use { source -> while (source.read(sink, 8192) != -1L) sink.clear() }
        assertEquals("Each whole percent is reported once, not each read", 101, reports.size)
        assertEquals(0f, reports.first()!!, 0f)
        assertEquals(1f, reports.last()!!, 0f)
        assertTrue(reports.zipWithNext().all { (a, b) -> a!! < b!! })
    }

    @Test fun anUnknownLengthReportsOnlyThatItIsLoading() {
        val reports = mutableListOf<Float?>()
        val raw = Buffer().write(ByteArray(300))
        val unknown = object : okhttp3.ResponseBody() {
            override fun contentType() = null
            override fun contentLength() = -1L
            override fun source() = raw
        }
        ProgressResponseBody(unknown) { reports += it }.source().use { source -> while (source.read(Buffer(), 50) != -1L) Unit }
        assertEquals(listOf<Float?>(null), reports)
    }

    @Test fun aScreenListeningAfterTheRequestReachedTheNetworkStillSeesTheDownload() {
        val url = "http://127.0.0.1:9/late-listener-${System.nanoTime()}.jpg"
        val client = okhttp3.OkHttpClient.Builder().addInterceptor(ImageProgress.interceptor).addInterceptor { chain ->
            okhttp3.Response.Builder().request(chain.request()).protocol(okhttp3.Protocol.HTTP_1_1).code(200).message("OK")
                .body(ByteArray(100_000).toResponseBody("image/jpeg".toMediaType())).build()
        }.build()
        val response = client.newCall(okhttp3.Request.Builder().url(url).build()).execute()
        // The image loader raced ahead: the screen registers only now, before the body is read.
        val reports = mutableListOf<Float?>()
        val stop = ImageProgress.listen(url) { reports += it }
        response.body!!.source().use { source -> while (source.read(Buffer(), 8192) != -1L) Unit }
        stop()
        assertEquals(1f, reports.last()!!, 0f)
        val after = reports.size
        client.newCall(okhttp3.Request.Builder().url(url).build()).execute().body!!.source().use { source -> while (source.read(Buffer(), 8192) != -1L) Unit }
        assertEquals("A stopped listener hears nothing more", after, reports.size)
    }

    @Test fun theBarSitsOnTheTopEdgeOfTheFittedImage() {
        assertEquals("A wide image is letterboxed vertically", 25f, ImageProgress.fittedTop(100f, 100f, 200, 100), 0.001f)
        assertEquals("A tall image starts at the top", 0f, ImageProgress.fittedTop(100f, 100f, 100, 300), 0f)
        assertEquals("An unknown size uses the box", 0f, ImageProgress.fittedTop(100f, 100f, 0, 0), 0f)
    }
}
