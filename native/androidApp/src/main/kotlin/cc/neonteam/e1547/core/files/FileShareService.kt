package cc.neonteam.e1547.core.files

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import cc.neonteam.e1547.core.api.NativeSession
import cc.neonteam.e1547.feature.tasks.*
import dagger.hilt.android.qualifiers.ApplicationContext
import e1547.api.ApiPost
import java.io.File
import java.util.UUID
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.*

@Singleton
class FileShareService @Inject constructor(@ApplicationContext private val context: Context, private val downloads: DownloadService,
                                          private val shares: ShareCache) {
    suspend fun prepare(post: ApiPost, session: NativeSession): Uri = withContext(Dispatchers.IO) {
        val task = TaskRecord(identityId = session.identity.id, ownerHost = session.identity.host,
            ownerUsername = session.identity.username, action = TaskAction.DOWNLOAD, postId = post.id, createdAt = System.currentTimeMillis(),
            batchId = UUID.randomUUID().toString(), fileUrl = post.fileUrl, fileName = DownloadNames.forPost(post))
        // A recipient's URI grant can outlive the chooser. Keep completed files until explicit cache clear or OS eviction.
        val folder = shares.createFolder()
        var ready = false
        try {
            val target = File(folder, DownloadNames.displayName(requireNotNull(task.fileName)))
            downloads.fetch(task, session.config, destination = target) { _, _ -> }
            currentCoroutineContext().ensureActive()
            FileProvider.getUriForFile(context, "${context.packageName}.share_files", target).also { ready = true }
        } finally { shares.finish(folder, retain = ready) }
    }
}

fun shareFile(context: Context, uri: Uri, extension: String) {
    val type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension.lowercase()) ?: "application/octet-stream"
    val intent = Intent(Intent.ACTION_SEND).setType(type).putExtra(Intent.EXTRA_STREAM, uri)
        .apply { clipData = ClipData.newUri(context.contentResolver, "", uri) }.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    context.startActivity(Intent.createChooser(intent, null))
}
