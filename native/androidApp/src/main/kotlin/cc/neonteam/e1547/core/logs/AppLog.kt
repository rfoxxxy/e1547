package cc.neonteam.e1547.core.logs

import android.content.Context
import android.util.Log
import java.io.File
import cc.neonteam.e1547.BuildConfig
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** Redaction precedes Logcat, the live buffer and disk. Initialize once in Application. */
object AppLog {
    @Volatile private var active: DiagnosticStore? = null
    @Volatile private var verbose = false
    @Synchronized fun initialize(context: Context, debug: Boolean) {
        if (active != null) return
        // Resolve only the path here. Directory creation happens on the IO dispatcher.
        active = DiagnosticStore(File(context.applicationInfo.dataDir, "no_backup/diagnostics"), debug, console = ::console)
            .also { it.setVerbose(verbose) }
    }
    val store: DiagnosticStore get() = checkNotNull(active) { "AppLog.initialize must run before opening diagnostics" }
    fun setVerbose(value: Boolean) { verbose = value; active?.setVerbose(value) }
    fun record(level: DiagnosticLevel, source: String, event: String, attributes: Map<String, JsonElement> = emptyMap(), error: Throwable? = null) {
        val target = active
        if (target != null && !target.enabled(level)) return
        if (target == null && level < DiagnosticLevel.threshold(BuildConfig.DEBUG, verbose)) return
        val entry = DiagnosticEntry(time = System.currentTimeMillis(), level = level, source = source, event = event,
            attributes = JsonObject(attributes), error = error?.let { DiagnosticError(it.javaClass.name, it.message.orEmpty()) },
            stack = error?.stackTrace?.map(StackTraceElement::toString).orEmpty())
        if (target != null) target.record(entry) else console(DiagnosticRedactor.entry(entry).let { it.copy(stack = DiagnosticStack.compact(it.stack)) })
    }
    fun session(event: String, generation: Long) = record(DiagnosticLevel.INFO, "Session", event, mapOf("generation" to JsonPrimitive(generation)))
    fun failure(operation: String, kind: String, status: Int? = null) {
        record(DiagnosticLevel.WARN, "API", "request.failed", mapOf("operation" to JsonPrimitive(operation), "kind" to JsonPrimitive(kind), "status" to JsonPrimitive(status ?: 0)))
    }
    private fun console(entry: DiagnosticEntry) {
        val priority = when (entry.level) {
            DiagnosticLevel.TRACE -> Log.VERBOSE; DiagnosticLevel.DEBUG -> Log.DEBUG; DiagnosticLevel.INFO -> Log.INFO
            DiagnosticLevel.WARN -> Log.WARN; DiagnosticLevel.ERROR -> Log.ERROR
        }
        Log.println(priority, "E1547", entry.text())
    }
}
