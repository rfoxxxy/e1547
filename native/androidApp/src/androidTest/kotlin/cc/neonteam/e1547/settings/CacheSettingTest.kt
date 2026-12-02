package cc.neonteam.e1547.settings

import android.text.format.Formatter
import android.graphics.Bitmap
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.Surface
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.media.*
import cc.neonteam.e1547.feature.settings.CacheSetting
import cc.neonteam.e1547.probe.MediaProbeActivity
import cc.neonteam.e1547.theme.E1547Theme
import coil3.ImageLoader
import coil3.disk.DiskCache
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.*
import okio.Path.Companion.toOkioPath
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class CacheSettingTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun clearingDisablesRepeatRequestsAndShowsActualConcurrentRefill(): Unit = runBlocking {
        val root = File(compose.activity.cacheDir, "cache-ui-${UUID.randomUUID()}")
        val disk = DiskCache.Builder().directory(root.toOkioPath()).build()
        val loader = ImageLoader.Builder(compose.activity).diskCache(disk).build()
        val started = CountDownLatch(1); val release = CountDownLatch(1); val clears = AtomicInteger()
        val controlled = object : DiskCache by disk {
            override val size: Long get() = 2048L // Represents an active request refilling during clear.
            override fun clear() { clears.incrementAndGet(); started.countDown(); check(release.await(10, TimeUnit.SECONDS)); disk.clear() }
        }
        val service = CacheService(object : ImageLoader by loader { override val diskCache = controlled })
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            compose.runOnUiThread { compose.activity.setContent { E1547Theme {
                val state by service.state.collectAsState()
                Surface { Column(Modifier.safeDrawingPadding()) { CacheSetting(state, { scope.launch { service.measure() } }, { scope.launch { service.clear() } }) } }
            } } }
            compose.waitUntil(5_000) { service.state.value.bytes == 2048L }
            compose.onNodeWithText("Clear cache").performClick()
            assertTrue(withContext(Dispatchers.IO) { started.await(5, TimeUnit.SECONDS) })
            compose.onNodeWithText("Clearing…").assertIsDisplayed()
            compose.onNodeWithText("Clear cache").assertIsNotEnabled()
            screenshot("clearing")
            service.clear(); service.measure(); assertEquals(1, clears.get())
            release.countDown()
            compose.waitUntil(5_000) { service.state.value.operation == CacheOperation.IDLE }
            compose.onNodeWithText(Formatter.formatFileSize(compose.activity, 2048)).assertIsDisplayed()
            compose.onNodeWithText("Clear cache").assertIsEnabled()
            screenshot("refilled")
        } finally { release.countDown(); scope.cancel(); loader.shutdown(); root.deleteRecursively() }
    }

    @Test fun failedMeasurementEndsCalculatingAndRetryRecoversWithoutFalseZero(): Unit = runBlocking {
        val root = File(compose.activity.cacheDir, "cache-error-${UUID.randomUUID()}")
        val disk = DiskCache.Builder().directory(root.toOkioPath()).build()
        val loader = ImageLoader.Builder(compose.activity).diskCache(disk).build()
        val fail = java.util.concurrent.atomic.AtomicBoolean(true)
        val controlled = object : DiskCache by disk {
            override val size: Long get() = if (fail.get()) throw IOException("fixture size failure") else 4096L
        }
        val service = CacheService(object : ImageLoader by loader { override val diskCache = controlled })
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            compose.runOnUiThread { compose.activity.setContent { E1547Theme {
                val state by service.state.collectAsState()
                Surface { Column(Modifier.safeDrawingPadding()) { CacheSetting(state, { scope.launch { service.measure() } }, { scope.launch { service.clear() } }) } }
            } } }
            compose.waitUntil(5_000) { service.state.value.failed }
            compose.onNodeWithText("Size unavailable").assertIsDisplayed()
            compose.onNodeWithText("Calculating…").assertDoesNotExist()
            compose.onNodeWithText(Formatter.formatFileSize(compose.activity, 0)).assertDoesNotExist()
            compose.onNodeWithText(compose.activity.getString(R.string.cache_error)).assertIsDisplayed()
            screenshot("unavailable")
            fail.set(false)
            compose.onNodeWithText("Retry").performClick()
            compose.waitUntil(5_000) { service.state.value.bytes == 4096L }
            compose.onNodeWithText(Formatter.formatFileSize(compose.activity, 4096)).assertIsDisplayed()
            compose.onNodeWithText("Retry").assertDoesNotExist()
        } finally { scope.cancel(); loader.shutdown(); root.deleteRecursively() }
    }

    @Test fun failedClearKeepsRemainingSizeAndAllowsAnotherAttempt(): Unit = runBlocking {
        val root = File(compose.activity.cacheDir, "cache-clear-error-${UUID.randomUUID()}")
        val disk = DiskCache.Builder().directory(root.toOkioPath()).build()
        val loader = ImageLoader.Builder(compose.activity).diskCache(disk).build()
        val fail = java.util.concurrent.atomic.AtomicBoolean(true)
        val remaining = java.util.concurrent.atomic.AtomicLong(8192)
        val controlled = object : DiskCache by disk {
            override val size: Long get() = remaining.get()
            override fun clear() {
                if (fail.get()) throw IOException("fixture clear failure")
                remaining.set(0)
            }
        }
        val service = CacheService(object : ImageLoader by loader { override val diskCache = controlled })
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            compose.runOnUiThread { compose.activity.setContent { E1547Theme {
                val state by service.state.collectAsState()
                Surface { Column(Modifier.safeDrawingPadding()) { CacheSetting(state, { scope.launch { service.measure() } }, { scope.launch { service.clear() } }) } }
            } } }
            compose.waitUntil(5_000) { service.state.value.bytes == 8192L }
            compose.onNodeWithText("Clear cache").performClick()
            compose.waitUntil(5_000) { service.state.value.failed }
            compose.onNodeWithText(Formatter.formatFileSize(compose.activity, 8192)).assertIsDisplayed()
            compose.onNodeWithText(compose.activity.getString(R.string.cache_error)).assertIsDisplayed()
            compose.onNodeWithText("Clear cache").assertIsEnabled()
            fail.set(false)
            compose.onNodeWithText("Clear cache").performClick()
            compose.waitUntil(5_000) { service.state.value.bytes == 0L && !service.state.value.failed }
            compose.onNodeWithText(Formatter.formatFileSize(compose.activity, 0)).assertIsDisplayed()
            compose.onNodeWithText("Retry").assertDoesNotExist()
        } finally { scope.cancel(); loader.shutdown(); root.deleteRecursively() }
    }

    private fun screenshot(name: String) {
        val directory = File(compose.activity.cacheDir, "f31-ui-evidence").apply { mkdirs() }
        File(directory, "$name.png").outputStream().use { output ->
            check(compose.onRoot().captureToImage().asAndroidBitmap().compress(Bitmap.CompressFormat.PNG, 100, output))
        }
    }
}
