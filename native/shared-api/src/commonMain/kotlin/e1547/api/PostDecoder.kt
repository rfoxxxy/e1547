package e1547.api

import kotlinx.serialization.json.*

internal object PostDecoder {
    fun decode(body: String): ApiPost = fromObject(WireDecoders.item(body, "post"))

    /** Current e621 post shape (`v2=true&mode=extended`): media under `files`, counters under `stats`. */
    fun fromObject(post: JsonObject): ApiPost {
        val files = requireNotNull(post["files"] as? JsonObject) { "Missing file metadata" }
        val meta = requireNotNull(files["meta"] as? JsonObject) { "Missing file metadata" }
        val original = requireNotNull(files["original"] as? JsonObject) { "Missing original file" }
        val extension = requireNotNull(meta.optionalString("ext")) { "Missing file extension" }
        val rating = requireNotNull(post.string("rating")).also { require(it in setOf("s", "q", "e")) }
        val categoryTags = requireNotNull(post["tags"] as? JsonObject) { "Missing tags" }.mapValues { (_, value) ->
            requireNotNull(value as? JsonArray) { "Invalid tag category" }.map { tag ->
                requireNotNull(tag as? JsonPrimitive).also { require(it.isString) }.content
            }
        }
        val stats = requireNotNull(post["stats"] as? JsonObject) { "Missing stats" }
        val score = requireNotNull((stats["score"] as? JsonObject)?.int("total")) { "Missing score" }
        val uploader = requireNotNull(post.long("uploader_id")) { "Missing uploader" }
        val favorites = requireNotNull(stats.int("fav_count")) { "Missing favorite count" }
        val deleted = requireNotNull((post["flags"] as? JsonObject)?.bool("deleted")) { "Missing deletion state" }
        val pools = requireNotNull(post["pools"] as? JsonArray) { "Missing pools" }.map {
            requireNotNull((it as? JsonPrimitive)?.longOrNull) { "Invalid pool id" }
        }
        val sampleUrl = if (meta.bool("has_sample") == true) (files["sample"] as? JsonObject)?.optionalString("jpg") else null
        val video = (files["video"] as? JsonObject)?.takeIf { it.bool("has") != false }
        val relations = post["relationships"] as? JsonObject
        val variants = buildList {
            fun addVariant(item: JsonObject?, role: String, container: String? = null) {
                val url = item?.optionalString("url") ?: return
                val format = container ?: item.optionalString("ext")
                    ?: url.substringBefore('?').substringBefore('#').substringAfterLast('.', "").takeIf { it.isNotBlank() }
                add(MediaVariant(url, format, item.string("codec"), item.int("width"),
                    item.int("height"), (item["fps"] as? JsonPrimitive)?.doubleOrNull, role))
            }
            val videoOriginal = video?.get("original") as? JsonObject
            addVariant(videoOriginal ?: original, "original", extension.takeIf { videoOriginal == null })
            if (videoOriginal != null && original.string("url") != videoOriginal.string("url")) addVariant(original, "original", extension)
            (video?.get("variants") as? JsonObject)?.forEach { (format, value) -> addVariant(value as? JsonObject, "variant", format) }
            (video?.get("samples") as? JsonObject)?.forEach { (_, value) -> addVariant(value as? JsonObject, "sample") }
            if (sampleUrl != null && none { it.url == sampleUrl }) add(MediaVariant(sampleUrl, "jpg", null,
                (files["sample"] as? JsonObject)?.int("width"), (files["sample"] as? JsonObject)?.int("height"), null, "sample"))
        }
        val favoriteState = stats["is_favorited"] as? JsonPrimitive
        return ApiPost(
            id = requireNotNull(post.long("id")) { "Missing post id" },
            previewUrl = (files["preview"] as? JsonObject)?.optionalString("jpg"),
            fileUrl = original.optionalString("url"), mediaVariants = variants, sampleUrl = sampleUrl,
            width = requireNotNull(original.int("width")), height = requireNotNull(original.int("height")),
            fileExtension = extension, fileSize = requireNotNull(meta.long("size")),
            tags = categoryTags,
            uploaderId = uploader, uploaderName = post.string("uploader_name"),
            createdAt = post.string("created_at").orEmpty(), updatedAt = post.string("updated_at"),
            score = score, vote = stats.int("vote"), deleted = deleted,
            rating = rating, favoriteCount = favorites,
            favorited = stats.bool("is_favorited") ?: false, commentCount = stats.int("comment_count") ?: 0,
            description = post.string("description").orEmpty(), sources = post.strings("sources"),
            poolIds = pools, parentId = relations?.long("parent_id"),
            children = relations?.longs("children").orEmpty(),
            hasChildren = (post["has"] as? JsonObject)?.bool("children") ?: false,
            deletionReason = post.string("deletion_reason"),
            favoriteStateKnown = favoriteState?.let { !it.isString && it.booleanOrNull != null } == true,
        )
    }

    /** Similar-posts endpoints: `results` carries the order, `post_data` the posts it can describe. */
    fun similar(body: String): List<ApiPostSummary> {
        val root = Json.parseToJsonElement(body).jsonObject
        val data = requireNotNull(root["post_data"] as? JsonArray) { "Missing post data" }
            .map { summary(it.jsonObject) }.associateBy { it.id }
        val results = requireNotNull(root["results"] as? JsonArray) { "Missing results" }
        return results.mapNotNull { data[requireNotNull(it.jsonObject.long("post_id")) { "Missing result id" }] }
    }

    private fun summary(post: JsonObject): ApiPostSummary {
        val rating = requireNotNull(post.string("rating")).also { require(it in setOf("s", "q", "e")) }
        fun words(key: String): List<String> {
            val value = requireNotNull(post[key] as? JsonPrimitive) { "Missing $key" }.also { require(it.isString) }
            return value.content.split(' ').filter(String::isNotEmpty)
        }
        return ApiPostSummary(
            id = requireNotNull(post.long("id")) { "Missing post id" },
            previewUrl = post.optionalString("preview_url"), sampleUrl = post.optionalString("sample_url"),
            fileUrl = post.optionalString("file_url"),
            width = requireNotNull(post.int("width")), height = requireNotNull(post.int("height")),
            fileExtension = requireNotNull(post.optionalString("file_ext")), fileSize = requireNotNull(post.long("size")),
            tags = words("tags"), rating = rating,
            uploaderId = requireNotNull(post.long("uploader_id")) { "Missing uploader" }, uploaderName = post.string("uploader"),
            createdAt = post.string("created_at").orEmpty(),
            score = requireNotNull(post.int("score")) { "Missing score" },
            favoriteCount = requireNotNull(post.int("fav_count")) { "Missing favorite count" },
            favorited = post.bool("is_favorited") ?: false, commentCount = post.int("comment_count") ?: 0,
            deleted = "deleted" in words("flags"),
            poolIds = words("pools").map { requireNotNull(it.toLongOrNull()) { "Invalid pool id" } },
        )
    }

    private fun JsonObject.optionalString(key: String): String? {
        val value = get(key) ?: return null
        if (value == JsonNull) return null
        require(value is JsonPrimitive && value.isString) { "Invalid string metadata" }
        return value.content
    }
}
