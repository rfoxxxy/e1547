package cc.neonteam.e1547.core.logs

import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.attribute.BasicFileAttributes
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.encodeToString

/** App-owned diagnostic storage. All retained or emitted values are already sanitized. */
class DiagnosticStore(
    private val directory: File,
    private val debug: Boolean,
    private val dispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val now: () -> Long = System::currentTimeMillis,
    private val console: (DiagnosticEntry) -> Unit = {},
    private val flushMillis: Long = 5_000,
) {
    private val lock = Any()
    private val io = Mutex()
    private val scope = CoroutineScope(SupervisorJob() + dispatcher)
    private val scheduled = AtomicBoolean(false)
    private val dedupe = DiagnosticDedupe()
    private var verbose = false
    private var sequence = 0L
    private var currentName = newName()
    private val pending = mutableListOf<DiagnosticEntry>()
    private var live = emptyList<DiagnosticEntry>()
    private val mutableState = MutableStateFlow(DiagnosticSnapshot(recording = DiagnosticLevel.threshold(debug, false)))
    val state = mutableState.asStateFlow()
    init { scope.launch { while (isActive) { delay(flushMillis); runCatching { flush() } } } }

    fun setVerbose(value: Boolean) = synchronized(lock) { verbose = value; publish() }
    fun enabled(level: DiagnosticLevel): Boolean = synchronized(lock) { level >= DiagnosticLevel.threshold(debug, verbose) }
    fun record(entry: DiagnosticEntry) {
        synchronized(lock) {
            if (entry.level < DiagnosticLevel.threshold(debug, verbose)) return
            val safe = DiagnosticRedactor.entry(entry).let { it.copy(stack = DiagnosticStack.compact(it.stack)) }
            accept(dedupe.add(safe))
            if (pending.size >= LIVE_LIMIT && scheduled.compareAndSet(false, true)) scope.launch {
                try { flush() } catch (_: IOException) { } finally { scheduled.set(false) }
            }
        }
    }
    private fun accept(values: List<DiagnosticEntry>) {
        if (values.isEmpty()) return
        val accepted = values.map { it.copy(id = ++sequence) }
        live = (live + accepted).takeLast(LIVE_LIMIT)
        pending += accepted
        accepted.forEach(console)
        publish()
    }
    private fun publish(failed: Boolean = mutableState.value.persistenceFailed) {
        mutableState.value = DiagnosticSnapshot(live, failed, DiagnosticLevel.threshold(debug, verbose))
    }

    suspend fun flush() = withContext(dispatcher) {
        io.withLock {
            val batch = synchronized(lock) {
                accept(dedupe.flush(now()))
                pending.toList().also { pending.clear() }
            }
            if (batch.isEmpty()) return@withLock
            try {
                ensureDirectory()
                RandomAccessFile(File(directory, currentName), "rw").use { file ->
                    val previous = file.length()
                    try { file.seek(previous); file.write(encode(batch)); file.fd.sync() }
                    catch (error: IOException) { runCatching { file.setLength(previous) }; throw error }
                }
                synchronized(lock) { publish(failed = false) }
                prune()
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                synchronized(lock) {
                    val retained = (batch + pending).takeLast(LIVE_LIMIT)
                    pending.clear(); pending += retained; publish(failed = true)
                }
                throw IOException("Diagnostic persistence failed", error)
            }
        }
    }
    suspend fun files(): List<DiagnosticFile> = withContext(dispatcher) { io.withLock { ensureDirectory(); listFiles() } }
    suspend fun tail(file: DiagnosticFile): DiagnosticPage = withContext(dispatcher) { io.withLock {
        DiagnosticReader(resolve(file)).use { it.previous(it.length) }
    } }
    suspend fun earlier(file: DiagnosticFile, before: Long): DiagnosticPage = withContext(dispatcher) { io.withLock {
        DiagnosticReader(resolve(file)).use { it.previous(before) }
    } }
    suspend fun next(file: DiagnosticFile, after: Long): DiagnosticPage = withContext(dispatcher) { io.withLock {
        DiagnosticReader(resolve(file)).use { if (it.length < after) it.previous(it.length) else it.next(after) }
    } }
    suspend fun delete(file: DiagnosticFile) = withContext(dispatcher) { io.withLock {
        val cutoff = synchronized(lock) { sequence }
        if (!resolve(file).delete()) throw IOException("Diagnostic deletion failed")
        if (file.name == currentName) {
            currentName = newName()
            synchronized(lock) { pending.removeAll { it.id <= cutoff }; publish(failed = false) }
        }
    } }
    suspend fun export(entries: List<DiagnosticEntry>): ByteArray = withContext(dispatcher) { encode(entries.map(DiagnosticRedactor::entry)) }
    suspend fun copy(entries: List<DiagnosticEntry>): String = withContext(dispatcher) {
        entries.joinToString("\n\n") { DiagnosticRedactor.entry(it).text() }
    }
    suspend fun close() {
        synchronized(lock) { accept(dedupe.flush(now(), all = true)) }
        try { flush() } finally { scope.cancel() }
    }
    private fun encode(entries: List<DiagnosticEntry>): ByteArray = entries.joinToString("", transform = {
        DiagnosticEntry.json.encodeToString(it) + "\n"
    }).toByteArray(Charsets.UTF_8)

    private fun ensureDirectory() {
        if (!directory.isDirectory && !directory.mkdirs()) throw IOException("Diagnostic storage unavailable")
    }
    private fun resolve(file: DiagnosticFile): File {
        if (!validName(file.name)) throw IOException("Invalid diagnostic file")
        val value = File(directory, file.name)
        if (!Files.isRegularFile(value.toPath(), LinkOption.NOFOLLOW_LINKS)) throw IOException("Diagnostic file unavailable")
        return value
    }
    private fun listFiles(): List<DiagnosticFile> {
        val files = directory.listFiles() ?: throw IOException("Diagnostic storage unavailable")
        return files.mapNotNull { file ->
            if (!validName(file.name) || !Files.isRegularFile(file.toPath(), LinkOption.NOFOLLOW_LINKS)) return@mapNotNull null
            val attributes = Files.readAttributes(file.toPath(), BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS)
            DiagnosticFile(file.name, attributes.creationTime().toMillis(), attributes.size(), file.name == currentName)
        }.sortedWith(compareByDescending<DiagnosticFile> { it.createdAt }.thenByDescending { it.name })
    }
    private fun prune() {
        val files = runCatching { listFiles() }.getOrDefault(emptyList())
        if (files.size <= 50) return
        val active = files.filter { it.current }
        val keep = (active + files.filterNot { it.current }.take(10 - active.size)).map { it.name }.toSet()
        files.filterNot { it.name in keep }.forEach { runCatching { resolve(it).delete() } }
    }
    companion object {
        const val LIVE_LIMIT = 500
        const val TAIL_LIMIT = 5_000
        const val PAGE_BYTES = 256 * 1_024
        private fun newName() = "diagnostics-${UUID.randomUUID()}.jsonl"
        private fun validName(value: String): Boolean = value.startsWith("diagnostics-") && value.endsWith(".jsonl") &&
            runCatching { UUID.fromString(value.removePrefix("diagnostics-").removeSuffix(".jsonl")).toString().equals(value.removePrefix("diagnostics-").removeSuffix(".jsonl"), true) }.getOrDefault(false)
    }
}

/** Bounded reads preserve complete UTF-8 lines and leave partial writes behind the cursor. */
private class DiagnosticReader(file: File) : AutoCloseable {
    private val input = RandomAccessFile(file, "r")
    val length = input.length()
    override fun close() = input.close()
    private fun read(offset: Long, count: Int): ByteArray {
        input.seek(offset); val bytes = ByteArray(count); input.readFully(bytes); return bytes
    }
    fun previous(before: Long): DiagnosticPage {
        val end = before.coerceIn(0, length)
        if (end == 0L) return DiagnosticPage(emptyList(), 0, 0)
        var from = end; var bytes = byteArrayOf(); var start = 0
        while (from > 0) {
            val next = (from - DiagnosticStore.PAGE_BYTES).coerceAtLeast(0)
            bytes = read(next, (from - next).toInt()) + bytes; from = next
            if (from == 0L || read(from - 1, 1)[0] == 10.toByte()) break
            val first = bytes.indexOf(10)
            if (first >= 0 && bytes.indices.any { it > first && bytes[it] == 10.toByte() }) { start = first + 1; break }
        }
        return parse(bytes, from, start)
    }
    fun next(after: Long): DiagnosticPage {
        val start = after.coerceIn(0, length)
        var cursor = start; var bytes = byteArrayOf()
        while (cursor < length) {
            val count = minOf(DiagnosticStore.PAGE_BYTES.toLong(), length - cursor).toInt()
            bytes += read(cursor, count); cursor += count
            if (bytes.contains(10)) break
        }
        return parse(bytes, start, 0)
    }
    private fun parse(bytes: ByteArray, from: Long, start: Int): DiagnosticPage {
        val result = mutableListOf<DiagnosticEntry>(); var cursor = start
        for (index in start until bytes.size) if (bytes[index] == 10.toByte()) {
            runCatching { DiagnosticEntry.json.decodeFromString<DiagnosticEntry>(String(bytes, cursor, index - cursor, Charsets.UTF_8)) }
                .getOrNull()?.takeIf { it.version == 1 }?.let { result += DiagnosticRedactor.entry(it).copy(id = from + cursor) }
            cursor = index + 1
        }
        return DiagnosticPage(result, from + start, from + cursor)
    }
}
