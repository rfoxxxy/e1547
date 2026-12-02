package cc.neonteam.e1547.links

import cc.neonteam.e1547.core.links.LinkParser
import java.io.File
import kotlinx.serialization.json.*
import org.junit.Assert.assertEquals
import org.junit.Test

class LinkFixtureTest {
    @Test fun identityRoutingKeepsCustomOriginsAndBasePathsSeparate() {
        assertEquals(false, LinkParser.matchesIdentity("https://custom.example:8443/posts/1", "https://custom.example"))
        assertEquals(false, LinkParser.matchesIdentity("https://other.example/posts/1", "https://custom.example"))
        assertEquals(1L, LinkParser.forIdentity("https://custom.example/booru/posts/1", "https://custom.example/booru")?.numericId)
        assertEquals(1L, LinkParser.forIdentity("http://e926.net/posts/1", "https://e926.net")?.numericId)
    }
    @Test fun allReferenceLinkVectorsMatch() {
        val cases = Json.parseToJsonElement(File("../contract-fixtures/behavior/links.json").readText()).jsonObject.getValue("cases").jsonArray
        cases.forEach { item ->
            val case = item.jsonObject
            val result = LinkParser.parse(case.getValue("input").jsonObject.getValue("url").jsonPrimitive.content)
            val actual = if (result == null) JsonNull else buildJsonObject {
                put("type", result.type)
                put("id", result.numericId?.let(::JsonPrimitive) ?: result.id?.let(::JsonPrimitive) ?: JsonNull)
                put("query", result.query?.let { query -> buildJsonObject { query.forEach { (key, value) -> put(key, value) } } } ?: JsonNull)
            }
            assertEquals(case.getValue("id").jsonPrimitive.content, case.getValue("expected"), actual)
        }
    }
}
