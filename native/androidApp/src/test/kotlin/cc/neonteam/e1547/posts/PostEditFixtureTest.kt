package cc.neonteam.e1547.posts

import cc.neonteam.e1547.feature.posts.PostEdit
import e1547.api.ApiPost
import java.io.File
import kotlinx.serialization.json.*
import org.junit.Assert.assertEquals
import org.junit.Test

class PostEditFixtureTest {
    @Test fun allReferenceEditVectorsMatch() {
        val cases = Json.parseToJsonElement(File("../contract-fixtures/behavior/post-edit.json").readText()).jsonObject.getValue("cases").jsonArray
        assertEquals(14, cases.size)
        fun JsonObject.string(name: String) = this[name]?.jsonPrimitive?.contentOrNull.orEmpty()
        fun JsonObject.strings(name: String) = getValue(name).jsonArray.map { it.jsonPrimitive.content }
        cases.forEach { element ->
            val case = element.jsonObject
            val input = case.getValue("input").jsonObject
            val p = input.getValue("post").jsonObject
            val e = input.getValue("edit").jsonObject
            val post = ApiPost(42, null, null, emptyList(), tags = p.getValue("tags").jsonObject.mapValues { (_, value) -> value.jsonArray.map { it.jsonPrimitive.content } },
                rating = p.string("rating"), description = p.string("description"), sources = p.strings("sources"), parentId = p["parentId"]?.jsonPrimitive?.longOrNull)
            val edit = PostEdit(e.strings("tags"), e.string("rating"), e.string("description"), e.strings("sources"), e["parentId"]?.jsonPrimitive?.longOrNull,
                e["editReason"]?.jsonPrimitive?.contentOrNull)
            val actual = if (case.getValue("operation").jsonPrimitive.content == "toForm") edit.toForm(post)?.let { fields ->
                JsonObject(fields.associate { it.name to (it.value?.let(::JsonPrimitive) ?: JsonNull) })
            } ?: JsonNull else edit.applyTo(post).let { updated -> buildJsonObject {
                put("tags", JsonObject(updated.tags.mapValues { (_, tags) -> JsonArray(tags.map(::JsonPrimitive)) }))
                put("rating", updated.rating); put("description", updated.description)
                put("sources", JsonArray(updated.sources.map(::JsonPrimitive)))
                put("parentId", updated.parentId?.let(::JsonPrimitive) ?: JsonNull)
            } }
            assertEquals(case.getValue("id").jsonPrimitive.content, case.getValue("expected"), actual)
        }
    }
}
