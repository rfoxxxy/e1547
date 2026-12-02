package e1547.api

import kotlinx.serialization.json.*

internal object AccountDecoder {
    fun decode(body: String): ApiAccount {
        val root = Json.parseToJsonElement(body).jsonObject
        val account = (root["user"] as? JsonObject) ?: root
        fun value(key: String) = account[key] as? JsonPrimitive
        return ApiAccount(
            id = requireNotNull(value("id")?.longOrNull),
            name = requireNotNull(value("name")?.contentOrNull),
            avatarId = value("avatar_id")?.longOrNull,
            hasCroppedAvatar = value("has_cropped_avatar")?.booleanOrNull ?: false,
            blacklistedTags = value("blacklisted_tags")?.contentOrNull,
            perPage = value("per_page")?.intOrNull,
            level = value("level")?.intOrNull,
            levelString = value("level_string")?.contentOrNull,
        )
    }
}
