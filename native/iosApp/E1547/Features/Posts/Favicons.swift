import SwiftUI
import UIKit

/// The reference's favicon table (`lib/shared/data/hosts.dart`), copied verbatim.
/// Each host has a bundled `<host>.png` from the reference's `assets/icon/favicons`.
enum Favicons {
    static let hosts: Set<String> = [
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
    ]
    static let aliases: [String: String] = [
        "archiveofourown.com": "archiveofourown.org", "co.llection.pics": "the-collection.booru.org", "curiouscat.live": "curiouscat.me",
        "derpiboo.ru": "derpibooru.org", "discord.gg": "discord.com", "e926.net": "e621.net",
        "exhentai.org": "e-hentai.org", "fav.me": "deviantart.com", "hath.network": "e-hentai.org",
        "pillowfort.io": "pillowfort.social", "pixiv.me": "pixiv.net", "subscribestar.com": "subscribestar.adult",
        "vk.me": "vk.com", "wikia.com": "fandom.com", "x.com": "twitter.com",
        "youtu.be": "youtube.com", "baraag.net": "mastodon.social", "cloudfront.net": "amazonaws.com",
        "mastodon.art": "mastodon.social", "pawb.fun": "mastodon.social", "meow.social": "mastodon.social",
        "sta.sh": "deviantart.com", "4cdn.org": "4chan.org", "bsky.network": "bsky.app",
        "bsky.social": "bsky.app", "cdn.donmai.us": "danbooru.donmai.us", "cohostcdn.org": "cohost.org",
        "discordapp.com": "discord.com", "desu-usergeneratedcontent.xyz": "desuarchive.org", "derpicdn.net": "derpibooru.org",
        "deviantart.net": "deviantart.com", "dropboxusercontent.com": "dropbox.com", "facdn.net": "furaffinity.net",
        "fbcdn.net": "facebook.com", "furrycdn.org": "furbooru.org", "ibb.co": "imgbb.com",
        "ib.metapix.net": "inkbunny.net", "i.kym-cdn.com": "knowyourmeme.com", "media.tumblr.com": "tumblr.com",
        "ngfiles.com": "newgrounds.com", "patreonusercontent.com": "patreon.com", "pximg.net": "pixiv.net",
        "redd.it": "reddit.com", "sinaimg.cn": "weibo.com", "sofurryfiles.com": "sofurry.com",
        "static.wikia.nocookie.net": "fandom.com", "twimg.com": "twitter.com", "ungrounded.net": "newgrounds.com",
        "userapi.com": "vk.com", "weibo.cn": "weibo.com", "wixmp.com": "deviantart.com",
        "us-east.host.bsky.network": "bsky.app", "us-west.host.bsky.network": "bsky.app",
    ]

    /// A known host, its alias, or the same for the host one label up; nil for other sites and non-web sources.
    static func host(for url: String) -> String? {
        guard let host = URL(string: url)?.host(), !host.isEmpty else { return nil }
        var name = host.lowercased()
        if name.hasPrefix("www.") { name.removeFirst(4) }
        if hosts.contains(name) { return name }
        if let alias = aliases[name] { return alias }
        guard let dot = name.firstIndex(of: "."), dot != name.lastIndex(of: ".") else { return nil }
        let parent = String(name[name.index(after: dot)...])
        if hosts.contains(parent) { return parent }
        return aliases[parent]
    }

    static func image(for host: String) -> UIImage? { UIImage(named: host + ".png") }
}

/// A source link's site icon; unknown sites show a globe.
struct SiteFavicon: View {
    let url: String
    @ScaledMetric(relativeTo: .body) private var size = 16.0
    var body: some View {
        Group {
            if let host = Favicons.host(for: url), let image = Favicons.image(for: host) {
                Image(uiImage: image).resizable().interpolation(.high)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                Image(systemName: "globe").resizable().scaledToFit().foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
