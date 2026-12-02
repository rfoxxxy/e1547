package cc.neonteam.e1547.core.logs

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

@Serializable enum class DiagnosticLevel { TRACE, DEBUG, INFO, WARN, ERROR;
    companion object {
        fun threshold(debug: Boolean, verbose: Boolean) = when { verbose -> TRACE; debug -> DEBUG; else -> INFO }
    }
}
@Serializable data class DiagnosticError(val type: String, val message: String)
@Serializable data class DiagnosticEntry(
    val id: Long = 0, val time: Long, val level: DiagnosticLevel, val source: String, val event: String,
    val attributes: JsonObject = JsonObject(emptyMap()), val error: DiagnosticError? = null,
    val stack: List<String> = emptyList(), val version: Int = 1,
) {
    val message: String get() = holes.replace(event) { match ->
        attributes[match.groupValues[1]]?.let { if (it is JsonPrimitive && it.isString) it.content else it.toString() } ?: match.value
    }
    fun text(): String = buildString {
        append(level.name.padEnd(5)); append(" | "); append(timeFormat.format(Instant.ofEpochMilli(time)))
        append(" | "); append(source); append(": "); append(message)
        attributes.forEach { (key, value) -> append("\n  "); append(key); append(": "); append(value) }
        error?.let { append("\n  ! "); append(it.type); append(": "); append(it.message) }
        stack.forEach { append("\n    "); append(it) }
    }
    companion object {
        // Android ICU requires both literal braces to be escaped.
        private val holes = Regex("\\{(\\w+)\\}")
        private val timeFormat = DateTimeFormatter.ofPattern("HH:mm:ss.SSS").withZone(ZoneId.systemDefault())
        val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    }
}
data class DiagnosticFile(val name: String, val createdAt: Long, val bytes: Long, val current: Boolean)
data class DiagnosticPage(val entries: List<DiagnosticEntry>, val start: Long, val end: Long)
data class DiagnosticSnapshot(val entries: List<DiagnosticEntry> = emptyList(), val persistenceFailed: Boolean = false,
                              val recording: DiagnosticLevel = DiagnosticLevel.INFO)

/** Match the reference: three leading frames, app frames, elided runs, then 15 + a remainder marker. */
object DiagnosticStack {
    fun compact(frames: List<String>): List<String> {
        val kept = mutableListOf<String>()
        var elided = 0
        fun collapse() { if (elided > 0) { kept += "<$elided frames elided>"; elided = 0 } }
        frames.forEachIndexed { index, frame ->
            if (index < 3 || "cc.neonteam.e1547" in frame) { collapse(); kept += frame } else elided++
        }
        collapse()
        return if (kept.size <= 15) kept else kept.take(15) + "+${kept.size - 15} more"
    }
}
