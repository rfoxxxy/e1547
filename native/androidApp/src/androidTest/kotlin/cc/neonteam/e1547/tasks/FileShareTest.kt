package cc.neonteam.e1547.tasks

import android.content.Context
import android.provider.OpenableColumns
import androidx.test.core.app.ApplicationProvider
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.files.*
import cc.neonteam.e1547.core.identity.IdentitySecrets
import cc.neonteam.e1547.core.media.CacheService
import cc.neonteam.e1547.core.storage.IdentitySummary
import cc.neonteam.e1547.probe.*
import e1547.api.ApiPost
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import coil3.ImageLoader
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test

class FileShareTest {
    @Test fun clearDuringPreparationKeepsActiveOriginalAndDurableDownloadThenRecountsCompletedShare(): Unit = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val sessions = ApiSessionProvider()
        val shares = ShareCache(context)
        val loader = ImageLoader.Builder(context).diskCache(null).build()
        val cache = CacheService(loader, shares)
        val durable = File(context.filesDir, "cache-preservation-${java.util.UUID.randomUUID()}").apply { writeText("active download") }
        val started = CountDownLatch(1); val release = CountDownLatch(1)
        val bytes = ByteArray(1024) { (it % 251).toByte() }
        LoopbackServer { started.countDown(); release.await(10, TimeUnit.SECONDS); ProbeResponse(bytes, "application/octet-stream") }.use { server ->
            try {
                val session = sessions.replace(IdentitySummary("share-cache-fixture", server.baseUrl, "", 0), IdentitySecrets())
                val work = async(Dispatchers.Default) {
                    FileShareService(context, DownloadService(context), shares).prepare(ApiPost(42, null, server.baseUrl, emptyList(), fileExtension = "bin"), session)
                }
                assertTrue(withContext(Dispatchers.IO) { started.await(5, TimeUnit.SECONDS) })
                cache.clear()
                assertFalse(cache.state.value.failed)
                assertEquals("active download", durable.readText())
                release.countDown()
                val uri = withTimeout(5_000) { work.await() }
                assertArrayEquals(bytes, context.contentResolver.openInputStream(uri)!!.use { it.readBytes() })
                cache.measure(); assertTrue(requireNotNull(cache.state.value.bytes) >= bytes.size)
                cache.clear(); assertEquals(0L, cache.state.value.bytes)
                assertEquals("active download", durable.readText())
            } finally { release.countDown(); sessions.invalidate(); loader.shutdown(); durable.delete() }
        }
    }

    @Test fun fileProviderSharesExactNamedOriginalFromCacheWithoutDurableTransferArtifacts(): Unit = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val bytes = ByteArray(64 * 1024) { (it % 251).toByte() }; val sessions = ApiSessionProvider()
        val before = File(context.filesDir, "transfers").list()?.toSet().orEmpty()
        LoopbackServer { ProbeResponse(bytes, "application/octet-stream") }.use { server ->
            try {
                val session = sessions.replace(IdentitySummary("share-fixture", server.baseUrl, "", 0), IdentitySecrets())
                val post = ApiPost(42, null, server.baseUrl + "/original.bin", emptyList(), fileExtension = "bin", tags = mapOf("artist" to listOf("zebra", "avoid_posting", "alpha")))
                val uri = FileShareService(context, DownloadService(context), ShareCache(context)).prepare(post, session)
                assertEquals("content", uri.scheme); assertEquals(context.packageName + ".share_files", uri.authority)
                assertArrayEquals(bytes, context.contentResolver.openInputStream(uri)!!.use { it.readBytes() })
                context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)!!.use {
                    assertTrue(it.moveToFirst()); assertEquals("zebra, alpha - 42.bin", it.getString(0))
                }
                assertEquals(before, File(context.filesDir, "transfers").list()?.toSet().orEmpty())
                assertEquals("shared_originals", uri.pathSegments.first())
                File(context.cacheDir, "shares/${uri.pathSegments[1]}").deleteRecursively()
            } finally { sessions.invalidate() }
        }
    }
    @Test fun canceledPreparationLeavesNoShareFileOrDurableTransfer(): Unit = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>(); val sessions = ApiSessionProvider()
        val cache = File(context.cacheDir, "shares"); val before = cache.list()?.toSet().orEmpty()
        val durableBefore = File(context.filesDir, "transfers").list()?.toSet().orEmpty()
        val started = CountDownLatch(1); val release = CountDownLatch(1)
        LoopbackServer { started.countDown(); release.await(10, TimeUnit.SECONDS); ProbeResponse(byteArrayOf(1, 2, 3), "application/octet-stream") }.use { server ->
            try {
                val session = sessions.replace(IdentitySummary("share-fixture", server.baseUrl, "", 0), IdentitySecrets())
                val work = launch(Dispatchers.Default) { FileShareService(context, DownloadService(context), ShareCache(context)).prepare(ApiPost(42, null, server.baseUrl, emptyList(), fileExtension = "bin"), session) }
                assertTrue(withContext(Dispatchers.IO) { started.await(10, TimeUnit.SECONDS) })
                work.cancel(); withTimeout(5_000) { work.join() }
                assertEquals(before, cache.list()?.toSet().orEmpty())
                assertEquals(durableBefore, File(context.filesDir, "transfers").list()?.toSet().orEmpty())
            } finally { release.countDown(); sessions.invalidate() }
        }
    }
}
