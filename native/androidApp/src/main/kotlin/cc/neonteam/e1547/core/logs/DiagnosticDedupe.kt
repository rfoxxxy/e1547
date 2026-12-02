package cc.neonteam.e1547.core.logs

import java.time.Instant
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** Invoked under the store's lock; entries have already crossed the redaction boundary. */
class DiagnosticDedupe(private val windowMillis: Long = 10_000) {
    private data class Key(val source: String, val event: String, val level: DiagnosticLevel, val errorType: String?, val attributes: JsonObject)
    private data class Window(val entry: DiagnosticEntry, val opened: Long, var passed: Int = 1,
                              var suppressed: Int = 0, var first: Long? = null, var last: Long? = null)
    private val windows = mutableMapOf<Key, Window>()
    fun add(entry: DiagnosticEntry): List<DiagnosticEntry> {
        if (entry.event == suppressedEvent) return listOf(entry)
        val key = Key(entry.source, entry.event, entry.level, entry.error?.type, entry.attributes)
        val old = windows[key]
        if (old != null && entry.time - old.opened < windowMillis) {
            val limit = if (entry.level == DiagnosticLevel.ERROR) 10 else 3
            if (old.passed < limit) { old.passed++; return listOf(entry) }
            old.suppressed++; if (old.first == null) old.first = entry.time; old.last = entry.time
            return emptyList()
        }
        windows[key] = Window(entry, entry.time)
        return listOfNotNull(old?.summary(entry.time), entry)
    }
    fun flush(now: Long, all: Boolean = false): List<DiagnosticEntry> {
        val closed = windows.filterValues { all || now - it.opened >= windowMillis }
        closed.keys.forEach(windows::remove)
        return closed.values.mapNotNull { it.summary(now) }
    }
    private fun Window.summary(now: Long): DiagnosticEntry? = if (suppressed == 0) null else DiagnosticEntry(
        time = now, level = entry.level, source = entry.source, event = suppressedEvent,
        attributes = buildJsonObject {
            put("event", entry.event); put("count", suppressed)
            put("first_seen", Instant.ofEpochMilli(requireNotNull(first)).toString())
            put("last_seen", Instant.ofEpochMilli(requireNotNull(last)).toString())
        })
    companion object { const val suppressedEvent = "Suppressed {count} repeats of {event}" }
}
