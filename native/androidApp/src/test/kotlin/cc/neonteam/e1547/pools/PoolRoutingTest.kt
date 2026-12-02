package cc.neonteam.e1547.pools

import cc.neonteam.e1547.core.links.LinkParser
import cc.neonteam.e1547.feature.follows.savedExpressionRoute
import cc.neonteam.e1547.feature.pools.PoolReaderLocation
import cc.neonteam.e1547.poolLinkRoute
import cc.neonteam.e1547.ui.navigation.Destination
import cc.neonteam.e1547.ui.navigation.Route
import java.net.URLEncoder
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class PoolRoutingTest {
    @Test fun poolSearchLinkRetainsAllCriteriaAcrossRouteRestore() {
        val query = linkedMapOf("search[name_matches]" to "otter & fox + 雪", "search[description_matches]" to "chapter 1",
            "search[creator_name]" to "artist_name", "search[is_active]" to "false", "search[category]" to "series",
            "search[order]" to "post_count", "search[unknown]" to "preserve-me")
        val url = "/pools?" + query.entries.joinToString("&") { "${encode(it.key)}=${encode(it.value)}" }
        val route = poolLinkRoute(requireNotNull(LinkParser.parse(url)))
        val restored = Json.decodeFromString<Route>(Json.encodeToString(route))
        assertEquals(Destination.POOLS, restored.destination)
        assertNotNull("A pool search route must carry the decoded query", restored.argument)
        assertEquals(query, Json.decodeFromString<Map<String, String>>(requireNotNull(restored.argument)))
    }

    @Test fun numericPoolLinksKeepTheirExistingDetailRoute() {
        assertEquals(Route(Destination.POOLS, "42"), poolLinkRoute(requireNotNull(LinkParser.parse("/pools/42?ignored=yes"))))
        assertEquals("42", requireNotNull(PoolReaderLocation.fromArgument("42")).initialQuery)
    }

    @Test fun simplePoolFollowsUseReaderWithSeenOrNewestOrder() {
        for (unseen in listOf(0, 3)) {
            val route = savedExpressionRoute("pool:42", unseen)
            assertEquals(Destination.POOL_POSTS, route.destination)
            val argument = Json.parseToJsonElement(requireNotNull(route.argument)).jsonObject
            assertEquals(42L, argument.getValue("id").jsonPrimitive.long)
            assertEquals(unseen > 0, argument["newest"]?.jsonPrimitive?.boolean ?: false)
            val restored = Json.decodeFromString<Route>(Json.encodeToString(route))
            assertEquals(if (unseen > 0) "42 order:new" else "42", requireNotNull(PoolReaderLocation.fromArgument(restored.argument)).initialQuery)
        }
    }

    @Test fun compoundAndNonPoolFollowsKeepTheirExactSearch() {
        for (expression in listOf("pool:42 rating:s", "cat pool:42", "pool:42 order:new", "pool:42 pool:43",
            "-pool:42", "pool:999999999999999999999999", " blue_fox  rating:s ")) {
            for (unseen in listOf(0, 4)) assertEquals(Route(Destination.SEARCH, expression), savedExpressionRoute(expression, unseen))
        }
    }

    private fun encode(value: String) = URLEncoder.encode(value, Charsets.UTF_8.name())
}
