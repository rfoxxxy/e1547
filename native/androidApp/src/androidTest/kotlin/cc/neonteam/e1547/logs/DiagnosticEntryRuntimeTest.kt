package cc.neonteam.e1547.logs

import androidx.test.ext.junit.runners.AndroidJUnit4
import cc.neonteam.e1547.core.logs.DiagnosticDedupe
import cc.neonteam.e1547.core.logs.DiagnosticEntry
import cc.neonteam.e1547.core.logs.DiagnosticError
import cc.neonteam.e1547.core.logs.DiagnosticLevel
import cc.neonteam.e1547.core.logs.DiagnosticRedactor
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

/** These patterns must execute on Android ICU; host-JVM regex acceptance is insufficient. */
@RunWith(AndroidJUnit4::class)
class DiagnosticEntryRuntimeTest {
    @Test fun messageTemplatesAndSuppressionSummariesCompileAndRenderOnAndroid() {
        val entry = DiagnosticEntry(time = 0, level = DiagnosticLevel.INFO, source = "runtime",
            event = "Processed {count}; {missing}; literal } {raw-name}", attributes = buildJsonObject { put("count", 7) })
        assertEquals("Processed 7; {missing}; literal } {raw-name}", entry.message)
        assertTrue(entry.text().contains(entry.message))

        val dedupe = DiagnosticDedupe()
        repeat(5) { dedupe.add(entry.copy(event = "request.completed", attributes = buildJsonObject {})) }
        val summary = dedupe.flush(10_000).single()
        assertEquals("Suppressed 2 repeats of request.completed", summary.message)
    }

    @Test fun allRedactionPatternsRunOnAndroidIncludingNestedBracesAndCredentials() {
        val raw = DiagnosticEntry(time = 0, level = DiagnosticLevel.ERROR, source = "session=SourceSecret",
            event = "GET https://URLUser:URLPassword@example.test/path?other=QuerySecret#FragmentSecret\nbody={\"password\":\"NestedTextSecret\",\"message\":\"token=EmbeddedSecret\"}",
            attributes = buildJsonObject {
                put("list", buildJsonArray { add(buildJsonObject { put("api%5Fkey", "ArraySecret"); put("safe", "kept") }) })
            }, error = DiagnosticError("Failure", "Authorization: Bearer HeaderSecret\napi_key=FirstSecret RemainingSecret\nBasic QmFzaWNTZWNyZXQ="),
            stack = listOf("cookie: CookieSecret; other=CookieTailSecret", "eyJhbGciOiJIUzI1NiJ9.eyJzZWNyZXQiOiJ2YWx1ZSJ9.signature"))
        val sanitized = DiagnosticRedactor.entry(raw).text()
        for (secret in listOf("SourceSecret", "URLUser", "URLPassword", "QuerySecret", "FragmentSecret", "NestedTextSecret", "EmbeddedSecret",
            "ArraySecret", "HeaderSecret", "FirstSecret", "RemainingSecret", "QmFzaWNTZWNyZXQ", "CookieSecret", "CookieTailSecret", "eyJhbGci")) {
            assertFalse("Credential escaped Android redaction: $secret", sanitized.contains(secret))
        }
        assertTrue(sanitized.contains("kept")); assertTrue(sanitized.contains("[redacted]"))
        assertEquals("api_key=[redacted]\nstatus=200", DiagnosticRedactor.text("api_key=alpha beta\nstatus=200"))
        assertEquals("request completed status=200", DiagnosticRedactor.text("request completed status=200"))
    }
}
