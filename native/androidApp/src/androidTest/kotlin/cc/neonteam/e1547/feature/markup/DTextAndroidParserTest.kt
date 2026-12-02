package cc.neonteam.e1547.feature.markup

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.isActive
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

/** Android uses ICU regex: JVM conformance alone cannot validate this parser. */
@RunWith(AndroidJUnit4::class)
class DTextAndroidParserTest {
    @Test fun canonicalCorpusOnAndroidIcu() {
        val assets = InstrumentationRegistry.getInstrumentation().targetContext.assets
        val directory = "behavior/dtext"
        var count = 0
        assets.list(directory).orEmpty().filter { it.endsWith(".json") }.sorted().forEach { file ->
            val cases = assets.open("$directory/$file").bufferedReader().use { Json.parseToJsonElement(it.readText()).jsonArray }
            cases.forEach { raw ->
                val fixture = raw.jsonObject
                val input = fixture.getValue("input").jsonPrimitive.content
                val label = file + ": " + fixture.getValue("label").jsonPrimitive.content
                assertEquals(label, fixture.getValue("expected"), Json.parseToJsonElement(DTextParser.parse(input).toCanonicalJson()))
                count++
            }
        }
        assertEquals("Every frozen case must run on Android ICU", 162, count)
    }

    @Test fun largeMultibyteDocumentAndCancellationOnAndroid() = runBlocking {
        val text = "Привет 日本語 🎉 abc ".repeat(70_000)
        assertEquals(2_240_000, text.toByteArray(Charsets.UTF_8).size)
        val start = System.nanoTime()
        val document = withTimeout(15_000) {
            withContext(Dispatchers.Default) {
                val context = coroutineContext
                DTextParser.parse(text) { !context.isActive }
            }
        }
        assertEquals(text, document?.children?.single()?.children?.single()?.content)
        android.util.Log.i("DTextConformance", "Android ICU 2240000 bytes parsed in ${(System.nanoTime() - start) / 1_000_000} ms")
        assertNull(DTextParser.parse(text) { true })
    }
}
