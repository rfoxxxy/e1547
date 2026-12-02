package cc.neonteam.e1547.feature.posts

import java.util.Locale
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** The reference's favicon table (`lib/shared/data/hosts.dart`), copied verbatim; each host has `assets/favicons/<host>.png`. */
object Favicons {
    const val DIRECTORY = "favicons"
    val hosts = setOf(
        "e621.net", "linktr.ee", "carrd.co", "artfight.net", "artstation.com", "archiveofourown.org",
        "aryion.com", "derpibooru.org", "deviantart.com", "furaffinity.net", "furrynetwork.com", "furrystation.com",
        "hentai-foundry.com", "hiccears.com", "imgbb.com", "imgur.com", "inkbunny.net", "itaku.ee",
        "pillowfort.social", "pixiv.net", "pornhub.com", "redgifs.com", "skeb.jp", "sofurry.com",
        "toyhou.se", "tumblr.com", "tumbex.com", "newgrounds.com", "yiff.life", "weasyl.com",
        "webtoons.com", "aethy.com", "bsky.app", "bilibili.com", "blogspot.com", "cohost.org",
        "facebook.com", "instagram.com", "mastodon.social", "nijie.info", "pawoo.net", "plurk.com",
        "privatter.net", "reddit.com", "tiktok.com", "twitter.com", "vk.com", "weibo.com",
        "youtube.com", "picarto.tv", "piczel.tv", "twitch.tv", "artconomy.com", "boosty.to",
        "buymeacoffee.com", "commishes.com", "gumroad.com", "etsy.com", "fanbox.cc", "fiverr.com",
        "itch.io", "ko-fi.com", "patreon.com", "redbubble.com", "subscribestar.adult", "amazonaws.com",
        "catbox.moe", "drive.google.com", "dropbox.com", "mega.nz", "onedrive.live.com", "agn.ph",
        "4chan.org", "chakatsden.com", "danbooru.donmai.us", "desuarchive.org", "e-hentai.org", "fluffy-community.com",
        "furbooru.org", "gelbooru.com", "snootbooru.com", "rule34.paheal.net", "rule34.xxx", "u18chan.com",
        "img.booru.org", "catarchive.booru.org", "trashdump.booru.org", "zoo.booru.org", "the-collection.booru.org", "curiouscat.me",
        "discord.com", "fandom.com", "f-list.net", "knowyourmeme.com", "neocities.org", "steamcommunity.com",
        "t.me", "trello.com", "web.archive.org", "wordpress.com", "wikimedia.org",
    )
    val aliases = mapOf(
        "archiveofourown.com" to "archiveofourown.org", "co.llection.pics" to "the-collection.booru.org", "curiouscat.live" to "curiouscat.me",
        "derpiboo.ru" to "derpibooru.org", "discord.gg" to "discord.com", "e926.net" to "e621.net",
        "exhentai.org" to "e-hentai.org", "fav.me" to "deviantart.com", "hath.network" to "e-hentai.org",
        "pillowfort.io" to "pillowfort.social", "pixiv.me" to "pixiv.net", "subscribestar.com" to "subscribestar.adult",
        "vk.me" to "vk.com", "wikia.com" to "fandom.com", "x.com" to "twitter.com",
        "youtu.be" to "youtube.com", "baraag.net" to "mastodon.social", "cloudfront.net" to "amazonaws.com",
        "mastodon.art" to "mastodon.social", "pawb.fun" to "mastodon.social", "meow.social" to "mastodon.social",
        "sta.sh" to "deviantart.com", "4cdn.org" to "4chan.org", "bsky.network" to "bsky.app",
        "bsky.social" to "bsky.app", "cdn.donmai.us" to "danbooru.donmai.us", "cohostcdn.org" to "cohost.org",
        "discordapp.com" to "discord.com", "desu-usergeneratedcontent.xyz" to "desuarchive.org", "derpicdn.net" to "derpibooru.org",
        "deviantart.net" to "deviantart.com", "dropboxusercontent.com" to "dropbox.com", "facdn.net" to "furaffinity.net",
        "fbcdn.net" to "facebook.com", "furrycdn.org" to "furbooru.org", "ibb.co" to "imgbb.com",
        "ib.metapix.net" to "inkbunny.net", "i.kym-cdn.com" to "knowyourmeme.com", "media.tumblr.com" to "tumblr.com",
        "ngfiles.com" to "newgrounds.com", "patreonusercontent.com" to "patreon.com", "pximg.net" to "pixiv.net",
        "redd.it" to "reddit.com", "sinaimg.cn" to "weibo.com", "sofurryfiles.com" to "sofurry.com",
        "static.wikia.nocookie.net" to "fandom.com", "twimg.com" to "twitter.com", "ungrounded.net" to "newgrounds.com",
        "userapi.com" to "vk.com", "weibo.cn" to "weibo.com", "wixmp.com" to "deviantart.com",
        "us-east.host.bsky.network" to "bsky.app", "us-west.host.bsky.network" to "bsky.app",
    )
    fun asset(host: String) = "$DIRECTORY/$host.png"

    /** A known host, its alias, or the same for the host one label up; null for other sites and non-web sources. */
    fun host(url: String): String? {
        val host = url.toHttpUrlOrNull()?.host?.takeIf(String::isNotEmpty) ?: return null
        val name = host.lowercase(Locale.ROOT).removePrefix("www.")
        if (name in hosts) return name
        aliases[name]?.let { return it }
        val dot = name.indexOf('.')
        if (dot < 0 || dot == name.lastIndexOf('.')) return null
        val parent = name.substring(dot + 1)
        if (parent in hosts) return parent
        return aliases[parent]
    }
}
