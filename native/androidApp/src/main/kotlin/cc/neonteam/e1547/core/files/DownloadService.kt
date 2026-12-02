package cc.neonteam.e1547.core.files

import android.content.Context
import android.os.SystemClock
import cc.neonteam.e1547.core.logs.AppLog
import cc.neonteam.e1547.core.logs.DiagnosticLevel
import cc.neonteam.e1547.core.media.MediaHttp
import cc.neonteam.e1547.core.media.remoteMediaUrl
import cc.neonteam.e1547.feature.tasks.*
import dagger.hilt.android.qualifiers.ApplicationContext
import e1547.api.ApiSessionConfig
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.*
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.Request

data class DownloadedFile(val file: File, val sha256: String, val size: Long)

@Singleton
class DownloadService @Inject constructor(@ApplicationContext private val context: Context) {
    private val directory get() = File(context.filesDir, "transfers").apply {
        if (!isDirectory) {
            val created = mkdirs()
            check(created || isDirectory)
            AppLog.record(DiagnosticLevel.DEBUG, "Downloads", "directory.ready", mapOf("created" to JsonPrimitive(created)))
        }
    }
    fun file(id: Long): File = File(directory, "$id.original")
    fun remove(id: Long) { file(id).delete() }
    suspend fun fetch(task: TaskRecord, config: ApiSessionConfig, destination: File = file(task.id), progress: suspend (Long, Long) -> Unit): DownloadedFile = coroutineScope {
        val url = remoteMediaUrl(task.fileUrl) ?: throw TaskException(TaskError.INVALID_FILE)
        val request = Request.Builder().url(url).apply { config.headersForUrl(url).forEach { (key, value) -> header(key, value) } }.build()
        val call = MediaHttp.client.newCall(request)
        val transfer = async(Dispatchers.IO) {
            try { call.execute().use { response ->
                if (!response.isSuccessful) {
                    val challenge = response.header("cf-mitigated")?.equals("challenge", true) == true
                    throw TaskException(when {
                        challenge -> TaskError.CHALLENGE
                        response.code == 401 -> TaskError.AUTHENTICATION
                        response.code == 403 -> TaskError.FORBIDDEN
                        response.code == 404 -> TaskError.NOT_FOUND
                        response.code == 429 -> TaskError.RATE_LIMITED
                        else -> TaskError.SERVER
                    })
                }
                if (response.header("cf-mitigated")?.equals("challenge", true) == true) throw TaskException(TaskError.CHALLENGE)
                val body = response.body ?: throw TaskException(TaskError.INVALID_RESPONSE)
                if (body.contentType()?.subtype == "html" && task.fileName?.substringAfterLast('.') !in setOf("html", "htm")) throw TaskException(TaskError.INVALID_RESPONSE)
                val total = body.contentLength().takeIf { it >= 0 } ?: 0L
                val target = destination
                val digest = MessageDigest.getInstance("SHA-256")
                var bytes = 0L
                var updated = 0L
                body.byteStream().use { input ->
                    val output = try { FileOutputStream(target, false) } catch (_: java.io.IOException) { throw TaskException(TaskError.STORAGE) }
                    try {
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        currentCoroutineContext().ensureActive()
                        val count = input.read(buffer)
                        if (count < 0) break
                        try { output.write(buffer, 0, count) } catch (_: java.io.IOException) { throw TaskException(TaskError.STORAGE) }; digest.update(buffer, 0, count); bytes += count
                        val now = SystemClock.elapsedRealtime()
                        if (now - updated >= 100) { progress(bytes, total); updated = now }
                    }
                    try { output.fd.sync() } catch (_: java.io.IOException) { throw TaskException(TaskError.STORAGE) }
                    } finally { try { output.close() } catch (_: java.io.IOException) { throw TaskException(TaskError.STORAGE) } }
                }
                if (total > 0 && bytes != total) throw TaskException(TaskError.INVALID_RESPONSE)
                currentCoroutineContext().ensureActive()
                progress(bytes, bytes)
                DownloadedFile(target, digest.digest().joinToString("") { "%02x".format(it) }, bytes)
            } } catch (error: Exception) {
                // Closing a socket to cancel can race its blocking read. Preserve cancellation
                // instead of letting the resulting IOException replace it in the async child.
                currentCoroutineContext().ensureActive()
                throw error
            }
        }
        // The awaiting coroutine is cancellable even when a socket read in the IO child is blocked.
        try { transfer.await() } finally { call.cancel() }
    }
}
