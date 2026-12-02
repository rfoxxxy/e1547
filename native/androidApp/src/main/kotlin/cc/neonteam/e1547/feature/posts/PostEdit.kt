package cc.neonteam.e1547.feature.posts

import e1547.api.ApiFormField
import e1547.api.ApiPost

data class PostEdit(val tags: List<String>, val rating: String, val description: String, val sources: List<String>,
    val parentId: Long?, val editReason: String? = null) {
    fun applyTo(post: ApiPost): ApiPost {
        val old = post.tags.values.flatten().toSet()
        val next = post.tags.mapValues { (_, values) -> values.filter { it in tags } }.toMutableMap()
        next["general"] = next["general"].orEmpty() + tags.filterNot { it in old }
        return post.copy(tags = next, rating = rating, description = description, sources = sources, parentId = parentId)
    }
    fun toForm(post: ApiPost): List<ApiFormField>? {
        val fields = mutableListOf<ApiFormField>()
        val oldTags = post.tags.values.flatten()
        val tagsDiff = oldTags.filterNot { it in tags }.map { "-$it" } + tags.filterNot { it in oldTags }
        if (tagsDiff.isNotEmpty()) fields += ApiFormField("post[tag_string_diff]", tagsDiff.joinToString(" "))
        val sourceDiff = post.sources.filterNot { it in sources }.map { "-$it" } + sources.filterNot { it in post.sources }
        if (sourceDiff.isNotEmpty()) fields += ApiFormField("post[source_diff]", sourceDiff.joinToString("\n"))
        if (post.parentId != parentId) fields += ApiFormField("post[parent_id]", parentId?.toString())
        if (post.description != description) fields += ApiFormField("post[description]", description)
        if (post.rating != rating) fields += ApiFormField("post[rating]", rating)
        if (fields.isEmpty()) return null
        editReason?.trim()?.takeIf(String::isNotEmpty)?.let { fields += ApiFormField("post[edit_reason]", it) }
        return fields
    }
    companion object {
        fun from(post: ApiPost) = PostEdit(post.tags.values.flatten(), post.rating, post.description, post.sources, post.parentId)
    }
}
