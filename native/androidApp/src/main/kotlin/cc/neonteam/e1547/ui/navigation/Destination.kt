package cc.neonteam.e1547.ui.navigation

import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import androidx.navigation3.runtime.NavKey
import cc.neonteam.e1547.R
import kotlinx.serialization.Serializable

@Serializable
enum class Destination(@StringRes val title: Int, @DrawableRes val icon: Int = R.drawable.ic_library) {
    BROWSE(R.string.nav_browse, R.drawable.ic_browse), FOLLOWS(R.string.nav_follows, R.drawable.ic_follows),
    FAVORITES(R.string.nav_favorites, R.drawable.ic_favorite), LIBRARY(R.string.nav_library),
    HOME(R.string.nav_home), HOT(R.string.nav_hot), SEARCH(R.string.nav_search, R.drawable.ic_search),
    TIMELINE(R.string.nav_timeline), SUBSCRIPTIONS(R.string.nav_subscriptions),
    POOLS(R.string.nav_pools), POOL_POSTS(R.string.pool_reader), BOOKMARKS(R.string.nav_bookmarks), FORUM(R.string.nav_forum),
    HISTORY(R.string.nav_history), TASKS(R.string.nav_tasks), ACCOUNTS(R.string.nav_accounts, R.drawable.ic_account),
    SETTINGS(R.string.nav_settings), LOGS(R.string.diagnostics_title), BLACKLIST(R.string.nav_blacklist), ABOUT(R.string.nav_about),
    POST(R.string.nav_post), POST_EDIT(R.string.post_edit), LINK(R.string.nav_link), PROBES(R.string.debug_media_probes),
    COMMENTS(R.string.community_comments), COMMENT(R.string.community_comment), TOPIC(R.string.forum_topic), REPLY(R.string.community_reply),
    REPLIES(R.string.community_replies),
    USER(R.string.user_title), WIKI(R.string.wiki_title), WIKIS(R.string.wiki_title), TAG(R.string.tags_info),
    MESSAGE(R.string.community_message), REPORT(R.string.community_report), FLAG(R.string.flag_title),
}
@Serializable
data class Route(val destination: Destination, val argument: String? = null) : NavKey

val primaryDestinations = listOf(Destination.BROWSE, Destination.FOLLOWS, Destination.FAVORITES, Destination.LIBRARY)
