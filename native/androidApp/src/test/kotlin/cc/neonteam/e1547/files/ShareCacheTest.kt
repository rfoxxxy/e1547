package cc.neonteam.e1547.files

import cc.neonteam.e1547.core.files.ShareCache
import java.io.File
import java.io.IOException
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Test

class ShareCacheTest {
    @Test fun clearMeasuresRemainingActiveBytesAndPreservesDurableNeighbors() {
        val root = Files.createTempDirectory("share-cache").toFile()
        try {
            val cache = ShareCache(File(root, "shares"))
            val saved = File(root, "saved-original").apply { writeText("durable") }
            val finished = cache.createFolder().also { File(it, "original").writeBytes(ByteArray(400)) }
            cache.finish(finished, retain = true)
            val active = cache.createFolder().also { File(it, "partial").writeBytes(ByteArray(200)) }
            assertEquals(600L, cache.size())
            cache.clear()
            assertFalse(finished.exists()); assertTrue(active.exists())
            assertEquals(200L, cache.size()); assertEquals("durable", saved.readText())
            cache.finish(active, retain = true)
            cache.clear(); assertEquals(0L, cache.size())
            val refill = cache.createFolder().also { File(it, "new").writeBytes(ByteArray(100)) }
            cache.finish(refill, retain = true); assertEquals(100L, cache.size())
        } finally { root.deleteRecursively() }
    }

    @Test fun canceledShareRemovesPartialFileAndUnavailableDirectoryCanBeRetried() {
        val root = Files.createTempDirectory("share-cache").toFile()
        try {
            val path = File(root, "shares").apply { writeText("not a directory") }
            val cache = ShareCache(path)
            assertThrows(IOException::class.java) { cache.size() }
            assertThrows(IOException::class.java) { cache.clear() }
            path.delete()
            val active = cache.createFolder().also { File(it, "partial").writeBytes(ByteArray(200)) }
            cache.finish(active, retain = false)
            assertFalse(active.exists()); assertEquals(0L, cache.size())
        } finally { root.deleteRecursively() }
    }
}
