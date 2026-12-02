import SwiftUI

/// e621 tag categories with the reference's per-brightness colors.
enum TagCategory: Int, CaseIterable, Sendable {
    case general = 0, artist = 1, contributor = 2, copyright = 3, character = 4, species = 5, invalid = 6, meta = 7, lore = 8

    /// The reference falls back to grey when a tag has no known category.
    static let unknownARGB: UInt32 = 0xFF9E9E9E

    init?(id: Int?) {
        guard let id, let category = Self(rawValue: id) else { return nil }
        self = category
    }
    /// A post's tag map is keyed by the category's wire name.
    init?(name: String) {
        guard let category = Self.allCases.first(where: { "\($0)" == name.lowercased() }) else { return nil }
        self = category
    }

    func argb(dark: Bool) -> UInt32 {
        switch self {
        case .general: dark ? 0xFF9CC9F0 : 0xFF4A9BE0
        case .species: dark ? 0xFFFF8A3D : 0xFFFF7A1A
        case .character: dark ? 0xFF66CC6E : 0xFF2DB84A
        case .copyright: dark ? 0xFFE366F0 : 0xFFD63ADF
        case .meta: dark ? 0xFFF5F5F5 : 0xFF4A4A4A
        case .lore: dark ? 0xFF2E9E4F : 0xFF1F8A46
        case .artist: dark ? 0xFFFFCA28 : 0xFFF7B500
        case .contributor: dark ? 0xFFA8A8A8 : 0xFFA3A3A3
        case .invalid: dark ? 0xFFFF4D6A : 0xFFF0384F
        }
    }

    /// A post's tag sections: non-empty categories in the reference's order, unknown ones after by name.
    static func sections(_ tags: [String: [String]]) -> [String] {
        tags.filter { !$0.value.isEmpty }.keys.sorted { lhs, rhs in
            switch (Self(name: lhs), Self(name: rhs)) {
            case let (left?, right?): left.rawValue < right.rawValue
            case (.some, nil): true
            case (nil, .some): false
            case (nil, nil): lhs < rhs
            }
        }
    }

    static func color(_ category: TagCategory?, scheme: ColorScheme) -> Color {
        Color(argb: category?.argb(dark: scheme == .dark) ?? unknownARGB)
    }
}

private extension Color {
    init(argb: UInt32) {
        self.init(.sRGB, red: Double((argb >> 16) & 0xFF) / 255, green: Double((argb >> 8) & 0xFF) / 255,
                  blue: Double(argb & 0xFF) / 255, opacity: Double((argb >> 24) & 0xFF) / 255)
    }
}

/// Warning pseudo-artists are not artists, for file names and recommendations alike.
enum ArtistTags {
    private static let warnings: Set<String> = ["epilepsy_warning", "conditional_dnp", "sound_warning", "avoid_posting"]
    static func filter(_ artists: [String]) -> [String] { artists.filter { !warnings.contains($0) } }
    /// One artist searches the tag itself; several search any of them.
    static func search(_ artists: [String]) -> String {
        artists.count == 1 ? artists[0] : artists.map { "~" + $0 }.joined(separator: " ")
    }
}

/// A post detail tag's status: a whole blacklist line, or a follow of exactly that tag.
enum TagMark: Sendable, Equatable {
    case blacklisted, notify, update, bookmark

    static func resolve(tag: String, blacklist: String, follows: [SavedExpression]) -> TagMark? {
        if blacklist.components(separatedBy: .newlines).contains(where: { $0.trimmingCharacters(in: .whitespaces) == tag }) {
            return .blacklisted
        }
        switch SavedExpression.lookup(tag, in: follows, text: \.expression)?.kind {
        case .notify: return .notify
        case .update: return .update
        case .bookmark: return .bookmark
        case nil: return nil
        }
    }

    var symbol: String {
        switch self {
        case .blacklisted: "nosign"
        case .notify: "bell.and.waves.left.and.right.fill"
        case .update: "person.badge.plus"
        case .bookmark: "bookmark.fill"
        }
    }
    var label: LocalizedStringKey {
        switch self {
        case .blacklisted: "tag.mark.blacklisted"
        case .notify: "tag.mark.notify"
        case .update: "tag.mark.update"
        case .bookmark: "tag.mark.bookmark"
        }
    }
}

/// The reference's category stripe beside a tag suggestion or preview row.
struct TagCategoryStripe: View {
    let category: TagCategory?
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .body) private var height = 28.0
    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(TagCategory.color(category, scheme: scheme))
            .frame(width: 5, height: height)
            .accessibilityHidden(true)
    }
}

/// Reference `ColoredCard`: a category stripe, widened to hold the tag's status mark.
struct TagChipLabel: View {
    let tag: String
    let category: TagCategory?
    let mark: TagMark?
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .subheadline) private var markWidth = 26.0
    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                TagCategory.color(category, scheme: scheme)
                if let mark {
                    Image(systemName: mark.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.black.opacity(0.78))
                        .accessibilityLabel(mark.label)
                }
            }
            .frame(width: mark == nil ? 5 : markWidth)
            Text(tag.replacingOccurrences(of: "_", with: " "))
                .font(.subheadline)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 6)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(uiColor: .secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(RoundedRectangle(cornerRadius: 6))
    }
}

/// Wraps chips onto as many rows as their widths need.
struct TagFlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for (index, size) in zip(row.indices, row.sizes) {
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }
    private struct Row { var indices: [Int] = []; var sizes: [CGSize] = []; var width: CGFloat = 0; var height: CGFloat = 0 }
    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [], row = Row()
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if !row.indices.isEmpty, row.width + spacing + size.width > width {
                rows.append(row); row = Row()
            }
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index); row.sizes.append(size)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}
