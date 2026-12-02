package cc.neonteam.e1547.feature.markup

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.*
import org.junit.Test

class DTextParserTest {
    @Test fun canonicalCorpus() {
        val corpus = generateSequence(File(System.getProperty("user.dir"))) { it.parentFile }
            .flatMap { sequenceOf(File(it, "contract-fixtures/behavior/dtext"), File(it, "native/contract-fixtures/behavior/dtext")) }
            .first { it.isDirectory }
        var count = 0
        corpus.listFiles().orEmpty().filter { it.extension == "json" }.sortedBy { it.name }.forEach { file ->
            Json.parseToJsonElement(file.readText()).jsonArray.forEach { raw ->
                val fixture = raw.jsonObject
                val input = fixture.getValue("input").jsonPrimitive.content
                val label = file.name + ": " + fixture.getValue("label").jsonPrimitive.content
                assertEquals(label, fixture.getValue("expected"), Json.parseToJsonElement(DTextParser.parse(input).toCanonicalJson()))
                count++
            }
        }
        assertEquals("Every frozen canonical case must execute", 162, count)
    }

    @Test fun arbitraryUnicodeIsPreservedAndCancellationDoesNotPublishPartialText() {
        val text = "Reader 日本語 🎉 " + "🌿comment e\u0301\n".repeat(200)
        val result = DTextParser.parse(text)
        assertTrue(result.toCanonicalJson().contains("日本語"))
        assertTrue(result.toCanonicalJson().contains("é"))
        assertNull(DTextParser.parse(text) { true })
        assertTrue(DTextParser.parse("before\u0000after").children.isEmpty())
    }

    @Test fun thumbnailLimitAndNestedSuperscriptsFollowReference() {
        val links = DTextParser.parse((1..12).joinToString(" ") { "thumb #$it" }).children.single().children.filter { it.type == "link" }
        assertEquals(10, links.count { it.attributes["idType"] == "thumb" })
        assertEquals(2, links.count { it.attributes["idType"] == "post" })
        val nested = DTextParser.parse("[sup][sub][sup][sub]value[/sub][/sup][/sub][/sup]")
        assertTrue(nested.toCanonicalJson().contains("\"type\":\"fragment\""))
    }
}
