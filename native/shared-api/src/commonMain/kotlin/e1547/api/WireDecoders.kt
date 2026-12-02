package e1547.api

import kotlinx.serialization.json.*

internal object WireDecoders {
    fun list(body: String, wrapper: String): List<JsonObject> {
        val root = Json.parseToJsonElement(body)
        val list = when (root) {
            is JsonArray -> root
            is JsonObject -> if (root.isEmpty()) JsonArray(emptyList())
                else requireNotNull(root[wrapper] as? JsonArray) { "Missing list wrapper" }
            else -> error("Expected a list")
        }
        return list.map { it.jsonObject }
    }
    fun item(body: String, wrapper: String): JsonObject {
        val root = Json.parseToJsonElement(body).jsonObject
        return (root[wrapper] as? JsonObject) ?: root
    }
    fun tag(value: JsonObject) = ApiTag(
        id = requireNotNull(value.long("id")), name = requireNotNull(value.string("name")),
        count = value.int("post_count") ?: 0, category = value.int("category") ?: 0,
    )
    fun preview(value: JsonObject) = ApiTagPreview(
        id = value.long("id"), name = requireNotNull(value.string("name")),
        category = value.int("category"), postCount = value.int("post_count") ?: value.int("postCount"),
        implies = value.strings("implies"), alias = value.string("alias"), resolved = value.string("resolved"),
    )
    fun alias(value: JsonObject) = ApiTagAlias(
        value.long("id") ?: 0, value.string("antecedent_name").orEmpty(),
        value.string("consequent_name").orEmpty(), value.string("status").orEmpty(),
    )
    fun pool(value: JsonObject) = ApiPool(
        id = requireNotNull(value.long("id")), name = requireNotNull(value.string("name")),
        description = value.string("description").orEmpty(), postIds = value.longs("post_ids"),
        postCount = value.int("post_count") ?: value.longs("post_ids").size,
        active = value.bool("is_active") ?: true, createdAt = value.string("created_at").orEmpty(),
        updatedAt = value.string("updated_at"),
    )
}
internal fun JsonObject.string(key: String): String? = (get(key) as? JsonPrimitive)?.contentOrNull
internal fun JsonObject.int(key: String): Int? = (get(key) as? JsonPrimitive)?.intOrNull
internal fun JsonObject.long(key: String): Long? = (get(key) as? JsonPrimitive)?.longOrNull
internal fun JsonObject.bool(key: String): Boolean? = (get(key) as? JsonPrimitive)?.booleanOrNull
internal fun JsonObject.strings(key: String): List<String> = (get(key) as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }.orEmpty()
internal fun JsonObject.longs(key: String): List<Long> = (get(key) as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.longOrNull }.orEmpty()
