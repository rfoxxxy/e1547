package cc.neonteam.e1547.core.files

import android.content.Context
import dagger.hilt.android.qualifiers.ApplicationContext
import java.io.File
import java.io.IOException
import java.util.UUID
import javax.inject.Inject
import javax.inject.Singleton

/** Temporary originals for sharing. An explicit cache clear keeps transfers still being prepared. */
@Singleton
class ShareCache internal constructor(private val root: File) {
    @Inject constructor(@ApplicationContext context: Context) : this(File(context.cacheDir, "shares"))
    private val active = mutableSetOf<File>()

    @Synchronized fun createFolder(): File {
        if (!root.isDirectory && !root.mkdirs()) throw IOException("Cannot create share cache")
        return File(root, UUID.randomUUID().toString()).also {
            if (!it.mkdir()) throw IOException("Cannot create share folder")
            active += it
        }
    }

    @Synchronized fun finish(folder: File, retain: Boolean) {
        if (!retain) folder.deleteRecursively()
        active -= folder
    }

    @Synchronized fun size(): Long = children().sumOf { folder ->
        folder.walkTopDown().onFail { _, error -> throw error }.filter { it.isFile }.sumOf { it.length() }
    }

    @Synchronized fun clear() {
        children().filter { it !in active }.forEach {
            if (!it.deleteRecursively()) throw IOException("Cannot clear share cache")
        }
    }

    private fun children(): Array<File> = if (!root.exists()) emptyArray()
        else root.listFiles() ?: throw IOException("Cannot read share cache")
}
