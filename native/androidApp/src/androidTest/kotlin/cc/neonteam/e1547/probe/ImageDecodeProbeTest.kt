package cc.neonteam.e1547.probe

import android.content.Context
import android.graphics.drawable.AnimatedImageDrawable
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import cc.neonteam.e1547.E1547Application
import coil3.DrawableImage
import coil3.request.ImageRequest
import coil3.request.SuccessResult
import coil3.size.ScaleDrawable
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ImageDecodeProbeTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()

    @Test
    fun coilDecodesEveryBundledImageIncludingAnimationAndLargeJpeg() = runBlocking {
        val loader = (context as E1547Application).newImageLoader(context)
        try {
            MediaFixture.entries.filterNot { it.isVideo }.forEach { fixture ->
                val result = loader.execute(ImageRequest.Builder(context).data(fixture.assetUri).size(512).build())
                assertTrue("${fixture.fileName}: $result", result is SuccessResult)
                val image = (result as SuccessResult).image
                assertTrue(image.width > 0 && image.height > 0)
                if (fixture == MediaFixture.GIF) {
                    val drawable = requireNotNull((image as? DrawableImage)?.drawable)
                    // Coil wraps animated images so they scale correctly to request bounds.
                    val decoded = (drawable as? ScaleDrawable)?.child ?: drawable
                    assertTrue("GIF decoded as ${decoded.javaClass.name}", decoded is AnimatedImageDrawable)
                }
            }
        } finally {
            loader.shutdown()
        }
    }

    @Test
    fun configuredNetworkLoaderHonorsNoStore() = runBlocking {
        val bytes = context.assets.open("media/sample.png").use { it.readBytes() }
        LoopbackServer {
            ProbeResponse(bytes, "image/png", headers = mapOf("Cache-Control" to "no-store"))
        }.use { server ->
            val loader = (context as E1547Application).newImageLoader(context)
            try {
                val url = "${server.baseUrl}/no-store.png"
                val result = loader.execute(ImageRequest.Builder(context).data(url).build())
                assertTrue(result is SuccessResult)
                server.takeRequest()
                val snapshot = loader.diskCache?.openSnapshot(url)
                snapshot?.close()
                assertTrue("no-store response entered Coil's disk cache", snapshot == null)
            } finally {
                loader.shutdown()
            }
        }
    }
}
