package cc.neonteam.e1547.core.files

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.webkit.MimeTypeMap
import cc.neonteam.e1547.R
import cc.neonteam.e1547.feature.tasks.*
import dagger.hilt.android.qualifiers.ApplicationContext
import java.io.File
import java.security.MessageDigest
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.*

data class FileRecovery(val output: Uri?, val matches: Boolean)
data class PublishedFile(val uri: Uri, val backup: Uri?)
private data class SavedDocument(val uri: Uri, val name: String, val flags: Int, val mime: String)

@Singleton
class MediaExporter @Inject constructor(@ApplicationContext private val context: Context) {
    private val resolver get() = context.contentResolver
    fun hasGrant(directory: String?): Boolean {
        val uri = directory?.let(Uri::parse) ?: return false
        if (uri.scheme != "content" || !DocumentsContract.isTreeUri(uri)) return false
        return resolver.persistedUriPermissions.any { permission ->
            permission.isWritePermission && permission.uri.authority == uri.authority &&
                runCatching { DocumentsContract.getTreeDocumentId(permission.uri) == DocumentsContract.getTreeDocumentId(uri) }.getOrDefault(false)
        }
    }
    suspend fun acceptDirectory(uri: Uri): String = withContext(Dispatchers.IO) {
        require(uri.scheme == "content" && DocumentsContract.isTreeUri(uri))
        resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        val root = DocumentsContract.buildDocumentUriUsingTree(uri, DocumentsContract.getTreeDocumentId(uri))
        val chosen = document(root)?.takeIf { it.mime == Document.MIME_TYPE_DIR } ?: throw TaskException(TaskError.FOLDER_REQUIRED)
        val target = if (chosen.name == "Pictures") {
            find(root, context.getString(R.string.app_name))?.takeIf { it.mime == Document.MIME_TYPE_DIR }?.uri ?: runCatching {
                DocumentsContract.createDocument(resolver, root, Document.MIME_TYPE_DIR, context.getString(R.string.app_name))
            }.getOrNull() ?: root
        } else root
        target.toString()
    }
    suspend fun directoryName(directory: String): String? = withContext(Dispatchers.IO) {
        runCatching {
            val uri = Uri.parse(directory)
            if (uri.authority == "com.android.externalstorage.documents") DocumentsContract.getDocumentId(uri).substringAfter(':')
            else document(uri)?.name
        }.getOrNull()
    }
    fun forget(directory: String?) {
        if (directory == null) return
        val uri = Uri.parse(directory)
        val matches = resolver.persistedUriPermissions.filter { it.uri.authority == uri.authority &&
            runCatching { DocumentsContract.getTreeDocumentId(it.uri) == DocumentsContract.getTreeDocumentId(uri) }.getOrDefault(false) }
        matches.forEach { resolver.releasePersistableUriPermission(it.uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION) }
    }
    suspend fun stage(task: TaskRecord, source: File, directory: String, created: suspend (Uri) -> Boolean): Uri = withContext(Dispatchers.IO) {
        if (!hasGrant(directory)) throw TaskException(TaskError.FOLDER_REQUIRED)
        val parent = Uri.parse(directory)
        val name = temporaryName(task)
        find(parent, name)?.let { DocumentsContract.deleteDocument(resolver, it.uri) }
        val uri = DocumentsContract.createDocument(resolver, parent, mime(task.fileName.orEmpty()), name) ?: throw TaskException(TaskError.STORAGE)
        var complete = false
        try {
            if (!created(uri)) throw CancellationException("Task canceled")
            source.inputStream().use { input ->
                (resolver.openOutputStream(uri, "wt") ?: throw TaskException(TaskError.STORAGE)).use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        currentCoroutineContext().ensureActive()
                        val count = input.read(buffer)
                        if (count < 0) break
                        output.write(buffer, 0, count)
                    }
                    output.flush()
                }
            }
            currentCoroutineContext().ensureActive()
            complete = true
            uri
        } catch (error: java.io.IOException) { throw TaskException(TaskError.STORAGE) }
        finally { if (!complete) runCatching { DocumentsContract.deleteDocument(resolver, uri) } }
    }
    /** Invoked only within the short publication transaction after the cancel/revision fences. */
    fun publish(task: TaskRecord): PublishedFile {
        val directory = task.directoryUri ?: throw TaskException(TaskError.FOLDER_REQUIRED)
        if (!hasGrant(directory)) throw TaskException(TaskError.PERMISSION)
        val parent = Uri.parse(directory)
        val temporary = task.temporaryUri?.let(Uri::parse) ?: throw TaskException(TaskError.INVALID_FILE)
        val staged = document(temporary)?.takeIf { it.name == temporaryName(task) } ?: throw TaskException(TaskError.INVALID_FILE)
        if (staged.flags and Document.FLAG_SUPPORTS_RENAME == 0) throw TaskException(TaskError.UNSUPPORTED_PROVIDER)
        val name = DownloadNames.displayName(requireNotNull(task.fileName))
        val existing = find(parent, name)?.takeIf { it.uri != temporary }
        val backup = existing?.let {
            if (it.flags and Document.FLAG_SUPPORTS_RENAME == 0) throw TaskException(TaskError.UNSUPPORTED_PROVIDER)
            DocumentsContract.renameDocument(resolver, it.uri, backupName(task)) ?: throw TaskException(TaskError.STORAGE)
        }
        try {
            val published = DocumentsContract.renameDocument(resolver, temporary, name) ?: throw TaskException(TaskError.STORAGE)
            if (document(published)?.name != name) {
                runCatching { DocumentsContract.renameDocument(resolver, published, temporaryName(task)) }
                throw TaskException(TaskError.STORAGE)
            }
            return PublishedFile(published, backup)
        } catch (error: Exception) {
            if (backup != null && find(parent, name) == null) runCatching { DocumentsContract.renameDocument(resolver, backup, name) }
            throw error
        }
    }
    fun finish(task: TaskRecord, published: PublishedFile) {
        published.backup?.let { uri -> if (document(uri)?.name == backupName(task)) runCatching { DocumentsContract.deleteDocument(resolver, uri) } }
        resolver.notifyChange(published.uri, null)
        // ExternalStorageProvider/MediaProvider indexes the final media name on close/rename.
    }
    /** Hashing remains cancellable and outside the Room publication transaction. */
    suspend fun inspectRecovery(task: TaskRecord): FileRecovery = inspectRecovery(artifact(task))
    suspend fun inspectRecovery(task: FileArtifact): FileRecovery = withContext(Dispatchers.IO) {
        val directory = task.directoryUri
        if (!hasGrant(directory)) throw TaskException(TaskError.PERMISSION)
        val output = find(Uri.parse(directory), DownloadNames.displayName(task.fileName))
        FileRecovery(output?.uri, output != null && digest(output.uri) == task.sha256)
    }
    /** Invoked under the same owner/task transaction as the final task status. */
    fun applyRecovery(task: TaskRecord, proof: FileRecovery): Uri? = applyRecovery(artifact(task), proof)
    fun applyRecovery(task: FileArtifact, proof: FileRecovery): Uri? {
        val directory = task.directoryUri
        if (!hasGrant(directory)) throw TaskException(TaskError.PERMISSION)
        val parent = Uri.parse(directory)
        val name = DownloadNames.displayName(task.fileName)
        val output = find(parent, name)
        if (output?.uri != proof.output) throw TaskException(TaskError.UNKNOWN_RESULT)
        if (output != null && proof.matches) {
            find(parent, backupName(task))?.let { if (!DocumentsContract.deleteDocument(resolver, it.uri)) throw TaskException(TaskError.STORAGE) }
            cleanup(task)
            return output.uri
        }
        val backup = find(parent, backupName(task))
        if (backup != null) {
            if (output != null) throw TaskException(TaskError.UNKNOWN_RESULT)
            if (DocumentsContract.renameDocument(resolver, backup.uri, name) == null) throw TaskException(TaskError.STORAGE)
        }
        cleanup(task)
        return null
    }
    fun cleanup(task: TaskRecord) {
        if (task.directoryUri == null) return
        cleanup(artifact(task))
    }
    fun cleanup(task: FileArtifact) {
        if (!hasGrant(task.directoryUri)) throw TaskException(TaskError.PERMISSION)
        find(Uri.parse(task.directoryUri), temporaryName(task))?.let {
            if (!DocumentsContract.deleteDocument(resolver, it.uri)) throw TaskException(TaskError.STORAGE)
        }
    }
    fun finishArtifact(task: FileArtifact) {
        if (!hasGrant(task.directoryUri)) throw TaskException(TaskError.PERMISSION)
        find(Uri.parse(task.directoryUri), backupName(task))?.let {
            if (!DocumentsContract.deleteDocument(resolver, it.uri)) throw TaskException(TaskError.STORAGE)
        }
        cleanup(task)
    }
    private fun artifact(task: TaskRecord) = FileArtifact(requireNotNull(task.workToken), task.id,
        task.directoryUri ?: throw TaskException(TaskError.FOLDER_REQUIRED), task.fileName ?: throw TaskException(TaskError.INVALID_FILE), task.sha256.orEmpty())
    private suspend fun digest(uri: Uri): String {
        val digest = MessageDigest.getInstance("SHA-256")
        (resolver.openInputStream(uri) ?: throw TaskException(TaskError.STORAGE)).use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) { currentCoroutineContext().ensureActive(); val count = input.read(buffer); if (count < 0) break; digest.update(buffer, 0, count) }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }
    private fun document(uri: Uri): SavedDocument? = resolver.query(uri, arrayOf(Document.COLUMN_DISPLAY_NAME, Document.COLUMN_FLAGS, Document.COLUMN_MIME_TYPE), null, null, null)?.use {
        if (it.moveToFirst()) SavedDocument(uri, it.getString(0), it.getInt(1), it.getString(2)) else null
    }
    private fun find(parent: Uri, name: String): SavedDocument? {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(parent, DocumentsContract.getDocumentId(parent))
        return resolver.query(children, arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_FLAGS, Document.COLUMN_MIME_TYPE), null, null, null)?.use { cursor ->
            var found: SavedDocument? = null
            while (cursor.moveToNext()) if (cursor.getString(1) == name) {
                found = SavedDocument(DocumentsContract.buildDocumentUriUsingTree(parent, cursor.getString(0)), name, cursor.getInt(2), cursor.getString(3)); break
            }
            found
        }
    }
    fun temporaryName(task: TaskRecord) = ".e1547-${task.id}-${requireNotNull(task.workToken)}.${DownloadNames.displayName(task.fileName ?: "bin").substringAfterLast('.')}"
    fun temporaryName(task: FileArtifact) = ".e1547-${task.taskId}-${task.token}.${DownloadNames.displayName(task.fileName).substringAfterLast('.')}"
    fun backupName(task: FileArtifact) = ".e1547-backup-${task.taskId}-${task.token}"
    private fun backupName(task: TaskRecord) = ".e1547-backup-${task.id}-${requireNotNull(task.workToken)}"
    private fun mime(name: String) = MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substringAfterLast('.').lowercase()) ?: "application/octet-stream"
    companion object { val INITIAL_DIRECTORY: Uri = DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", "primary:Pictures") }
}
