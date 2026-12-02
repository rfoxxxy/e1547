import SwiftUI

enum PoolCover: Equatable {
    case empty
    case blocked
    case image(Post)
}

/// The reference's pool card cover: the pool's first post, fetched with hidden posts included.
enum PoolCovers {
    /// The reference's tile height factor; a card's cover is 1 wide by 1.2 high.
    static let tileHeightFactor = 1.2

    static func coverIDs(_ pools: [NativePool], known: Set<Int64> = []) -> [Int64] {
        var seen = known
        return pools.compactMap(\.postIDs.first).filter { seen.insert($0).inserted }
    }

    /// `status:any` keeps deleted and flagged covers, as the reference's hidden id lookup does.
    static func query(_ ids: [Int64]) -> String { "id:" + ids.map(String.init).joined(separator: ",") + " status:any" }

    /// History thumbnails of a pool search are the covers of its first pools.
    static func thumbnailIDs(_ pools: [NativePool]) -> [Int64] { Array(coverIDs(pools).prefix(4)) }

    static func cover(for pool: NativePool, posts: [Int64: Post], blacklist: String) -> PoolCover {
        guard let id = pool.postIDs.first, let post = posts[id] else { return .empty }
        let rules = blacklist.components(separatedBy: .newlines)
        return BlacklistMatcher.deniers(for: post, rules: rules).isEmpty ? .image(post) : .blocked
    }

    /// Half the post grid's columns, between two and eight.
    static func columns(width: Double, tileWidth: Double) -> Int {
        let posts = max(1, Int(width / max(1, tileWidth)))
        return min(8, max(2, Int((Double(posts) * 0.5).rounded())))
    }
}

/// The reference's compact pool card: a cover, a title of up to two lines and the post count.
struct PoolCard: View {
    let pool: NativePool
    let cover: PoolCover
    let cache: MediaCacheService?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(.secondary.opacity(0.08))
                .aspectRatio(1 / PoolCovers.tileHeightFactor, contentMode: .fit)
                .overlay { coverContent }
                .clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 0) {
                Text(pool.name.replacingOccurrences(of: "_", with: " "))
                    .font(.subheadline).lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                AppQuantityText(.poolPosts, count: pool.postCount).font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 2)
        }
        .padding(.bottom, 8)
        .contentShape(Rectangle())
    }
    @ViewBuilder private var coverContent: some View {
        switch cover {
        case .empty: EmptyView()
        case .blocked:
            Image(systemName: "eye.slash").foregroundStyle(.secondary).accessibilityLabel("pool.coverHidden")
        case .image(let post):
            if let cache, let url = post.sampleURL ?? post.previewURL {
                cache.image(url).downsampling(size: CGSize(width: 1024, height: 1024))
                    .resizable().cancelOnDisappear(true).aspectRatio(contentMode: .fill)
                    .accessibilityHidden(true)
            }
        }
    }
}
