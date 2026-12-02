package cc.neonteam.e1547.logs

import cc.neonteam.e1547.core.logs.*
import cc.neonteam.e1547.feature.diagnostics.DiagnosticWindow
import java.io.File
import java.nio.file.Files
import java.util.UUID
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class DiagnosticsTest {
    @Test fun redactionPrecedesConsoleLiveDiskCopyAndExport() = runBlocking {
        val root = Files.createTempDirectory("diagnostics-test").toFile()
        val console = mutableListOf<DiagnosticEntry>()
        val store = DiagnosticStore(root, debug = false, console = { console.add(it) }, flushMillis = 3_600_000)
        try {
            val raw = entry("https://URLUser:URLPassword@example.test/?other=QuerySecret password=Text Secret", DiagnosticLevel.ERROR).copy(
                source = "session=SourceSecret", attributes = buildJsonObject {
                    put("nested", buildJsonObject { put("AUTHORIZATION", "NestedSecret"); put("api%5Fkey", "EncodedSecret") })
                    put("list", buildJsonArray { add(buildJsonObject { put("password", "ArraySecret"); put("safe", "kept") }) })
                    put("number", JsonPrimitive(Double.NaN))
                }, error = DiagnosticError("Failure", "Authorization: Bearer HeaderSecret\napi_key=FirstSecret RemainingSecret\nBearer BearerSecret"),
                stack = listOf("at cc.neonteam.e1547.Cookie cookie=StackSecret", "at https://StackUser:StackPassword@example.test/path"))
            store.record(raw); store.flush()
            val files = store.files()
            val saved = store.tail(files.single()).entries
            val output = console.joinToString { it.text() } + store.state.value.entries.joinToString { it.text() } +
                File(root, files.single().name).readText() + saved.joinToString { it.text() } +
                store.export(listOf(raw)).decodeToString() + store.copy(listOf(raw))
            listOf("URLUser", "URLPassword", "QuerySecret", "Text Secret", "SourceSecret", "NestedSecret", "EncodedSecret", "ArraySecret",
                "HeaderSecret", "FirstSecret", "RemainingSecret", "BearerSecret", "StackSecret", "StackUser", "StackPassword").forEach {
                assertFalse("Leaked credential: $it", output.contains(it))
            }
            assertTrue(output.contains("kept")); assertTrue(output.contains("[redacted]")); assertEquals(1, console.size)
        } finally { store.close(); root.deleteRecursively() }
    }

    @Test fun nestedFreeTextAndUnquotedValuesCannotHideCredentials() {
        val result = DiagnosticRedactor.text("""body={"password":"NestedSecret","message":"token=EmbeddedSecret"} detail='api_key=QuotedSecret'""")
        listOf("NestedSecret", "EmbeddedSecret", "QuotedSecret").forEach { assertFalse(result, result.contains(it)) }
        assertEquals("api_key=[redacted]\nstatus=200", DiagnosticRedactor.text("api_key=alpha beta\nstatus=200"))
        assertEquals("request completed status=200", DiagnosticRedactor.text("request completed status=200"))
        assertFalse(DiagnosticRedactor.text("GET /posts?custom=RelativeSecret").contains("RelativeSecret"))
        assertFalse(DiagnosticRedactor.text("https://OnlyUser@example.test/path").contains("OnlyUser"))
    }

    @Test fun duplicateWindowPassesThreeOrdinaryAndTenErrorsThenSummarizes() {
        val normal = DiagnosticDedupe()
        val emitted = (0 until 8).flatMap { normal.add(entry("repeated").copy(time = it.toLong())) }
        assertEquals(3, emitted.size)
        assertTrue(normal.flush(9_999).isEmpty())
        val summary = normal.flush(10_000).single()
        assertEquals(DiagnosticDedupe.suppressedEvent, summary.event)
        assertEquals(5, summary.attributes.getValue("count").jsonPrimitive.int)
        assertEquals("Suppressed 5 repeats of repeated", summary.message)
        assertTrue(normal.flush(20_000).isEmpty())
        val errors = DiagnosticDedupe()
        assertEquals(10, (0 until 17).flatMap { errors.add(entry("error", DiagnosticLevel.ERROR).copy(time = it.toLong())) }.size)
        assertEquals(7, errors.flush(10_000).single().attributes.getValue("count").jsonPrimitive.int)
    }

    @Test fun dedupeSeparatesSourceLevelAttributesAndErrorType() {
        val dedupe = DiagnosticDedupe()
        val base = entry("same")
        repeat(4) { dedupe.add(base) }
        assertEquals(1, dedupe.add(base.copy(source = "other")).size)
        assertEquals(1, dedupe.add(base.copy(level = DiagnosticLevel.WARN)).size)
        assertEquals(1, dedupe.add(base.copy(attributes = buildJsonObject { put("status", 500) })).size)
        assertEquals(1, dedupe.add(base.copy(error = DiagnosticError("Transport", "failure"))).size)
        assertEquals(1, dedupe.flush(1, all = true).size)
    }

    @Test fun compactStackPreservesHeadAppFramesAndFifteenLineCap() {
        val frames = (0..2).map { "framework.Head$it" } + (0..4).map { "framework.Other$it" } +
            (0..19).map { "cc.neonteam.e1547.Frame$it" }
        val compact = DiagnosticStack.compact(frames)
        assertEquals(frames.take(3), compact.take(3))
        assertEquals("<5 frames elided>", compact[3])
        assertEquals(16, compact.size)
        assertEquals("+9 more", compact.last())
    }

    @Test fun thresholdsAndLiveCapacityDoNotDiscardSavedEntries() = runBlocking {
        val root = Files.createTempDirectory("diagnostics-test").toFile()
        val store = DiagnosticStore(root, debug = false, flushMillis = 3_600_000)
        try {
            assertFalse(store.enabled(DiagnosticLevel.DEBUG)); assertTrue(store.enabled(DiagnosticLevel.INFO))
            store.setVerbose(true); assertTrue(store.enabled(DiagnosticLevel.TRACE)); store.setVerbose(false)
            repeat(620) { store.record(entry("entry $it")) }
            store.flush()
            assertEquals(500, store.state.value.entries.size)
            assertEquals("entry 120", store.state.value.entries.first().event)
            assertEquals(620, store.tail(store.files().single()).entries.size)
            assertEquals(DiagnosticLevel.DEBUG, DiagnosticLevel.threshold(debug = true, verbose = false))
        } finally { store.close(); root.deleteRecursively() }
    }

    @Test fun savedPagingPreservesEveryUtf8EntryAndOffsetWithoutDuplicates() = runBlocking {
        val root = Files.createTempDirectory("diagnostics-test").toFile()
        val store = DiagnosticStore(root, debug = true, flushMillis = 3_600_000)
        try {
            val expected = (0 until 7_000).map { entry("item $it 🦊 " + "x".repeat(30)) }
            val file = write(root, expected)
            var page = store.tail(file)
            assertTrue(page.start > 0); assertTrue(page.end - page.start <= DiagnosticStore.PAGE_BYTES)
            var result = page.entries
            while (page.start > 0) {
                val previous = page.start
                page = store.earlier(file, previous)
                assertTrue(page.start < previous); result = page.entries + result
            }
            assertEquals(expected.map { it.event }, result.map { it.event })
            assertEquals(result.size, result.map { it.id }.toSet().size)
        } finally { store.close(); root.deleteRecursively() }
    }

    @Test fun oversizedAndIncompleteFinalRecordsRemainReadable() = runBlocking {
        val root = Files.createTempDirectory("diagnostics-test").toFile()
        val store = DiagnosticStore(root, debug = true, flushMillis = 3_600_000)
        try {
            val big = entry("🦊".repeat(80_000)); val last = entry("last")
            val file = write(root, listOf(entry("first"), big))
            val path = File(root, file.name)
            val bytes = (DiagnosticEntry.json.encodeToString(last) + "\n").toByteArray()
            path.appendBytes(bytes.copyOfRange(0, bytes.size / 2))
            val tail = store.tail(file)
            assertEquals(big.event, tail.entries.last().event)
            path.appendBytes(bytes.copyOfRange(bytes.size / 2, bytes.size))
            val next = store.next(file, tail.end)
            assertEquals(listOf("last"), next.entries.map { it.event })
            assertTrue(store.next(file, next.end).entries.isEmpty())
        } finally { store.close(); root.deleteRecursively() }
    }

    @Test fun deletingActiveFileRotatesAndRetentionOnlyTouchesOwnedRegularFiles() = runBlocking {
        val root = Files.createTempDirectory("diagnostics-test").toFile()
        val foreign = File(root, "foreign.jsonl").apply { writeText("keep") }
        val invalid = File(root, "diagnostics-invalid.jsonl").apply { writeText("keep") }
        val directory = File(root, "diagnostics-${UUID.randomUUID()}.jsonl").apply { mkdir() }
        val outside = Files.createTempFile("diagnostics-target", ".jsonl").toFile().apply { writeText("outside") }
        val symlink = File(root, "diagnostics-${UUID.randomUUID()}.jsonl")
        Files.createSymbolicLink(symlink.toPath(), outside.toPath())
        val store = DiagnosticStore(root, debug = true, flushMillis = 3_600_000)
        try {
            repeat(49) { write(root, emptyList()) }
            store.record(entry("first")); store.flush()
            assertEquals(50, store.files().size)
            write(root, emptyList()); store.record(entry("second")); store.flush()
            assertEquals(10, store.files().size)
            val active = store.files().single { it.current }
            store.delete(active); store.record(entry("new session")); store.flush()
            val replacement = store.files().single { it.current }
            assertNotEquals(active.name, replacement.name)
            assertEquals(listOf("new session"), store.tail(replacement).entries.map { it.event })
            assertEquals("keep", foreign.readText()); assertEquals("keep", invalid.readText())
            assertTrue(directory.isDirectory); assertTrue(Files.isSymbolicLink(symlink.toPath())); assertEquals("outside", outside.readText())
            try { store.delete(DiagnosticFile("../outside.jsonl", 0, 0, false)); fail("Foreign path accepted") } catch (_: java.io.IOException) { }
        } finally { store.close(); root.deleteRecursively(); outside.delete() }
    }

    @Test fun diskFailureKeepsRedactedLiveEntriesAndRetryClearsFailure() = runBlocking {
        val parent = Files.createTempDirectory("diagnostics-test").toFile()
        val root = File(parent, "logs").apply { writeText("occupied") }
        val store = DiagnosticStore(root, debug = false, flushMillis = 3_600_000)
        try {
            store.record(entry("password=secret with spaces"))
            try { store.flush(); fail("Expected inaccessible storage") } catch (_: java.io.IOException) { }
            assertTrue(store.state.value.persistenceFailed)
            assertFalse(store.state.value.entries.single().text().contains("secret"))
            assertTrue(root.delete()); store.flush()
            assertFalse(store.state.value.persistenceFailed); assertEquals(1, store.tail(store.files().single()).entries.size)
        } finally { store.close(); parent.deleteRecursively() }
    }

    @Test fun frozenHeadStillHonorsSourceCapAndExplicitEarlierRows() {
        val window = DiagnosticWindow()
        window.replace((1L..500).map { entry("entry $it").copy(id = it) }); window.position(false)
        window.replace((2L..501).map { entry("entry $it").copy(id = it) })
        val visible = window.visible(DiagnosticLevel.entries.toSet(), DiagnosticLevel.INFO, "")
        assertEquals(500L, visible.first().id); assertEquals(499, visible.size)
        window.replace((501L..1_000).map { entry("entry $it").copy(id = it) })
        assertEquals(500, window.visible(DiagnosticLevel.entries.toSet(), null, "").size)
        window.newest(); assertNull(window.head)
        assertEquals(1_000L, window.visible(DiagnosticLevel.entries.toSet(), null, "").first().id)
        assertTrue(window.visible(setOf(DiagnosticLevel.ERROR), null, "").isEmpty())
    }

    @Test fun flushTimerPersistsWithoutOpeningTheViewer() = runBlocking {
        val root = Files.createTempDirectory("diagnostics-test").toFile()
        val store = DiagnosticStore(root, debug = false, flushMillis = 20)
        try {
            store.record(entry("timer"))
            kotlinx.coroutines.withTimeout(3_000) {
                while (store.files().isEmpty()) kotlinx.coroutines.delay(10)
            }
            assertEquals(listOf("timer"), store.tail(store.files().single()).entries.map { it.event })
        } finally { store.close(); root.deleteRecursively() }
    }

    private fun entry(event: String, level: DiagnosticLevel = DiagnosticLevel.INFO) = DiagnosticEntry(time = 0, level = level, source = "test", event = event)
    private fun write(root: File, entries: List<DiagnosticEntry>): DiagnosticFile {
        val name = "diagnostics-${UUID.randomUUID()}.jsonl"
        val file = File(root, name)
        file.writeText(entries.joinToString("") { DiagnosticEntry.json.encodeToString(it) + "\n" })
        return DiagnosticFile(name, file.lastModified(), file.length(), false)
    }
}
