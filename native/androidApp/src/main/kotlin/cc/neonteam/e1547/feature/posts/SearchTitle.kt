package cc.neonteam.e1547.feature.posts

/** The reference's post search titles that differ from the plain "Search". */
sealed interface SearchTitle {
    /** One uploader's posts; [name] is null for the signed-in account's own uploads. */
    data class Uploads(val name: String?) : SearchTitle

    companion object {
        /**
         * Reference `_PostPageTitle`: the first top-level `user:` term names the uploader, unless `order:rank`
         * or a `fav:` term claims the title first. A term without a value is no term, as in the reference's TagMap.
         */
        fun of(query: String, username: String): SearchTitle? {
            val terms = SearchExpression.parse(query).nodes.filterIsInstance<SearchNode.Tag>().filter { it.value.isNotEmpty() }
            fun term(key: String) = terms.firstOrNull { it.name == key }?.value
            if (term("order") == "rank" || term("fav") != null) return null
            val uploader = term("user") ?: return null
            return Uploads(uploader.takeUnless { username.isNotEmpty() && it.equals(username, ignoreCase = true) })
        }
    }
}
