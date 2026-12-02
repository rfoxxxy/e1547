package cc.neonteam.e1547.blacklist

import cc.neonteam.e1547.feature.blacklist.*
import java.io.File
import kotlinx.serialization.json.*
import org.junit.Assert.assertEquals
import org.junit.Test

class BlacklistFixtureTest {
    @Test fun allReferenceBlacklistVectorsMatch() {
        val cases = Json.parseToJsonElement(File("../contract-fixtures/behavior/blacklist.json").readText()).jsonObject.getValue("cases").jsonArray
        assertEquals(87, cases.size)
        cases.forEach { element ->
            val case = element.jsonObject
            val input = case.getValue("input").jsonObject
            val p = input.getValue("post").jsonObject
            fun int(name: String) = p.getValue(name).jsonPrimitive.int
            fun long(name: String) = p.getValue(name).jsonPrimitive.long
            fun bool(name: String) = p.getValue(name).jsonPrimitive.boolean
            fun string(name: String) = p[name]?.jsonPrimitive?.contentOrNull
            val post = BlacklistPost(long("id"), p.getValue("tags").jsonObject.mapValues { it.value.jsonArray.map { item -> item.jsonPrimitive.content } },
                int("score"), int("favCount"), bool("isFavorited"), string("rating").orEmpty(), string("ext").orEmpty(), int("width"), int("height"),
                long("size"), long("uploaderId"), string("uploaderName"), (p["pools"] as? JsonArray)?.map { it.jsonPrimitive.long }.orEmpty(), bool("isDeleted"))
            val rules = input.getValue("rules").jsonArray.map { it.jsonPrimitive.content }
            val actual = if (case.getValue("operation").jsonPrimitive.content == "isDeniedBy") JsonPrimitive(BlacklistMatcher.denies(post, rules))
                else JsonArray(BlacklistMatcher.deniers(post, rules).map(::JsonPrimitive))
            assertEquals(case.getValue("id").jsonPrimitive.content, case.getValue("expected"), actual)
        }
    }
}
