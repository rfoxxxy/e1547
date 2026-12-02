package cc.neonteam.e1547.feature.markup

/** The caller owns account filtering, deleted/hidden state, loading and activation. */
data class DTextThumbnailReference(val id: String, val href: String)

internal fun visibleDTextThumbnails(nodes: List<DTextNode>, path: String, revealed: Set<String>): List<DTextThumbnailReference> =
    nodes.flatMapIndexed { index, node ->
        val key = "$path/inline$index"
        when {
            node.type == "inline_spoiler" && key !in revealed -> emptyList()
            node.type == "link" && node.attributes["idType"] == "thumb" -> {
                val id = node.attributes["id"]
                val href = node.attributes["href"]
                if (id != null && href != null) listOf(DTextThumbnailReference(id, href)) else emptyList()
            }
            else -> visibleDTextThumbnails(node.children, key, revealed)
        }
    }
