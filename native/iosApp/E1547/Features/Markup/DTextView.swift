import SwiftUI
import UIKit

/// Embeddable native reader. Its parent owns vertical scrolling and navigation.
struct DTextView<Thumbnail: View>: View {
    let text: String
    let onOpenLink: (URL) -> Void
    private let thumbnailContent: ((DTextThumbnailReference) -> Thumbnail)?

    init(text: String, onOpenLink: @escaping (URL) -> Void) where Thumbnail == EmptyView {
        self.text = text; self.onOpenLink = onOpenLink; thumbnailContent = nil
    }

    /// The caller owns account/blacklist/deleted policy, loading and activation.
    /// The reader performs no media request and never invokes hidden spoiler slots.
    init(text: String, onOpenLink: @escaping (URL) -> Void,
         @ViewBuilder thumbnailContent: @escaping (DTextThumbnailReference) -> Thumbnail) {
        self.text = text; self.onOpenLink = onOpenLink; self.thumbnailContent = thumbnailContent
    }
    @State private var parsed: ParsedDText?
    @State private var revealed: Set<String> = []
    @State private var expanded: Set<String> = []
    @State private var anchors = DTextAnchorRegistry()

    var body: some View {
        Group {
            if let parsed, parsed.source == text {
                DTextBlocks(nodes: parsed.document.children, path: "root", revealed: $revealed, expanded: $expanded, anchors: anchors, thumbnailContent: thumbnailContent)
                    .textSelection(.enabled)
                    .background(alignment: .topLeading) {
                        DTextAnchorMarker(names: [], registry: anchors, documentRoot: true)
                            .frame(width: 1, height: 1).accessibilityHidden(true)
                    }
                    .environment(\.openURL, OpenURLAction { url in
                        if url.scheme == "dtext-spoiler" {
                            let key = url.path
                            if revealed.contains(key) { revealed.remove(key) } else { revealed.insert(key) }
                        } else if url.scheme == nil, url.path.isEmpty, let fragment = url.fragment {
                            let name = dtextNormalizeAnchor(fragment.removingPercentEncoding ?? fragment)
                            if name == "top" {
                                anchors.request(name)
                            } else if let parents = parsed.anchorPaths[name] {
                                expanded.formUnion(parents)
                                anchors.request(fragment)
                            } else { onOpenLink(url) }
                        } else { onOpenLink(url) }
                        return .handled
                    })
            } else if !text.isEmpty {
                ProgressView { Text("markup.loading", tableName: "Markup") }
            }
        }
        .task(id: text) {
            // No parsing in body: cancellable, isolated work; only this task's
            // unchanged input may publish. The result survives ordinary redraws.
            let source = text
            revealed.removeAll()
            let work = Task.detached(priority: .userInitiated) { () -> ParsedDText? in
                guard let document = DTextParser.parse(source, shouldCancel: { Task.isCancelled }) else { return nil }
                return ParsedDText(source: source, document: document, anchorPaths: dtextAnchorPaths(document.children), initiallyExpanded: dtextInitiallyExpanded(document.children))
            }
            let result = await withTaskCancellationHandler {
                await work.value
            } onCancel: { work.cancel() }
            guard !Task.isCancelled, let result else { return }
            expanded = result.initiallyExpanded
            parsed = result
        }
    }
}

private struct ParsedDText: Sendable {
    let source: String
    let document: DTextDocument
    let anchorPaths: [String: [String]]
    let initiallyExpanded: Set<String>
}

private struct DTextBlocks<Thumbnail: View>: View {
    let nodes: [DTextNode]
    let path: String
    @Binding var revealed: Set<String>
    @Binding var expanded: Set<String>
    let anchors: DTextAnchorRegistry
    let thumbnailContent: ((DTextThumbnailReference) -> Thumbnail)?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(nodes.indices, id: \.self) { index in
                DTextBlockView(node: nodes[index], path: "\(path)/\(index)", revealed: $revealed, expanded: $expanded, anchors: anchors, thumbnailContent: thumbnailContent)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DTextBlockView<Thumbnail: View>: View {
    let node: DTextNode
    let path: String
    @Binding var revealed: Set<String>
    @Binding var expanded: Set<String>
    let anchors: DTextAnchorRegistry
    let thumbnailContent: ((DTextThumbnailReference) -> Thumbnail)?
    var body: some View {
        content.background(alignment: .topLeading) {
            DTextAnchorMarker(names: dtextAnchors(node), registry: anchors).frame(width: 1, height: 1).accessibilityHidden(true)
        }
    }
    @ViewBuilder private var content: some View {
        switch node.type {
        case "paragraph", "literal_html":
            inline(node.children, prefix: node.attributes["prefix"] ?? "")
        case "header":
            inline(node.children).font(headerFont).accessibilityAddTraits(.isHeader)
        case "quote":
            HStack(alignment: .top, spacing: 12) {
                Rectangle().fill(DTextColors.resolve(node.attributes["color"]) ?? Color.secondary).frame(width: 3)
                DTextBlocks(nodes: node.children, path: path, revealed: $revealed, expanded: $expanded, anchors: anchors, thumbnailContent: thumbnailContent)
            }.fixedSize(horizontal: false, vertical: true)
        case "spoiler_block", "section":
            DisclosureGroup(isExpanded: Binding(get: { expanded.contains(path) }, set: { value in
                if value { expanded.insert(path) } else { expanded.remove(path) }
            })) {
                // A collapsed container must not instantiate a media loader,
                // even if a future DisclosureGroup implementation prelays content.
                if expanded.contains(path) {
                    DTextBlocks(nodes: node.children, path: path, revealed: $revealed, expanded: $expanded, anchors: anchors, thumbnailContent: thumbnailContent).padding(.top, 6)
                }
            } label: {
                if let title = node.attributes["title"] { Text(verbatim: title) }
                else if node.type == "section" { Text("markup.section", tableName: "Markup") }
                else { Text("markup.spoiler", tableName: "Markup") }
            }
        case "code_block", "raw_block_text":
            ScrollView(.horizontal) {
                Text(verbatim: node.content).font(.body.monospaced()).fixedSize(horizontal: true, vertical: false)
                    .padding(10)
            }.background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
        case "list":
            VStack(alignment: .leading, spacing: 6) {
                let items = node.collections["items"] ?? []
                ForEach(items.indices, id: \.self) { index in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: "•").accessibilityHidden(true)
                        DTextInlineView(nodes: items[index].children, path: "\(path)/item\(index)", revealed: revealed, thumbnailContent: thumbnailContent)
                    }.padding(.leading, CGFloat(max(0, (items[index].numbers["depth"] ?? 1) - 1)) * 16)
                }
            }
        case "table", "ltable":
            ScrollView(.horizontal) {
                Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                    let rows = dtextRows(node)
                    ForEach(rows.indices, id: \.self) { row in
                        GridRow {
                            let cells = rows[row].collections["cells"] ?? []
                            ForEach(cells.indices, id: \.self) { cell in
                                DTextInlineView(nodes: cells[cell].children, path: "\(path)/row\(row)/cell\(cell)", revealed: revealed, thumbnailContent: thumbnailContent)
                                    .fontWeight(cells[cell].attributes["cellType"] == "th" ? .semibold : .regular)
                                    .padding(8).frame(minWidth: 96, alignment: .topLeading)
                                    .overlay { Rectangle().stroke(.separator, lineWidth: 0.5) }
                            }
                        }
                    }
                }
            }
        default:
            inline(node.children)
        }
    }
    private func inline(_ children: [DTextNode], prefix: String = "") -> some View {
        DTextInlineView(nodes: children, path: path, prefix: prefix, revealed: revealed, thumbnailContent: thumbnailContent)
    }
    private var headerFont: Font {
        switch node.numbers["level"] ?? 1 {
        case 1: .title.bold()
        case 2: .title2.bold()
        case 3: .title3.bold()
        default: .headline
        }
    }
}

private struct DTextInlineView<Thumbnail: View>: View {
    let nodes: [DTextNode]
    let path: String
    var prefix = ""
    let revealed: Set<String>
    let thumbnailContent: ((DTextThumbnailReference) -> Thumbnail)?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(AttributedString(prefix) + dtextAttributed(nodes, path: path, revealed: revealed))
            if let thumbnailContent {
                let references = DTextThumbnailReferences.visible(in: nodes, path: path, revealed: revealed)
                if !references.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 8) {
                            ForEach(references.indices, id: \.self) { index in thumbnailContent(references[index]) }
                        }
                    }
                }
            }
        }
    }
}

func dtextAttributed(_ nodes: [DTextNode], path: String, revealed: Set<String>, inherited: AttributeContainer = AttributeContainer()) -> AttributedString {
    var output = AttributedString()
    for (index, node) in nodes.enumerated() {
        let key = "/\(path)/inline\(index)"
        var attributes = inherited
        switch node.type {
        case "bold": attributes.inlinePresentationIntent = (attributes.inlinePresentationIntent ?? []).union(.stronglyEmphasized)
        case "italic": attributes.inlinePresentationIntent = (attributes.inlinePresentationIntent ?? []).union(.emphasized)
        case "underline": attributes.underlineStyle = .single
        case "strikeout": attributes.strikethroughStyle = .single
        case "superscript": attributes.baselineOffset = 6; attributes.font = .caption
        case "subscript": attributes.baselineOffset = -3; attributes.font = .caption
        case "inline_code": attributes.font = .body.monospaced(); attributes.backgroundColor = .secondary.opacity(0.12)
        case "color": if let color = DTextColors.resolve(node.attributes["color"]) { attributes.foregroundColor = color }
        case "link":
            if let href = node.attributes["href"], let url = URL(string: href) { attributes.link = url }
        case "inline_spoiler":
            attributes.link = URL(string: "dtext-spoiler://toggle" + key)
            attributes.backgroundColor = .secondary.opacity(0.12)
        default: break
        }
        switch node.type {
        case "text", "inline_code": output.append(AttributedString(node.content, attributes: attributes))
        case "line_break": output.append(AttributedString("\n", attributes: attributes))
        case "internal_anchor": break
        case "inline_spoiler" where !revealed.contains(key):
            output.append(AttributedString(String(localized: "markup.spoiler.show", table: "Markup"), attributes: attributes))
        default:
            // Revealed spoiler text retains its toggle link, while a nested
            // content link overrides it only for that link's own text.
            output.append(dtextAttributed(node.children, path: key, revealed: revealed, inherited: attributes))
        }
    }
    return output
}
private func dtextRows(_ node: DTextNode) -> [DTextNode] {
    if node.type == "table_row" { return [node] }
    return (node.collections["rows"] ?? node.children).flatMap(dtextRows)
}
private func dtextAnchors(_ node: DTextNode) -> [String] {
    if node.type == "internal_anchor", let name = node.attributes["name"] { return [name] }
    // Nested blocks register their own targets at the more precise location.
    return node.collections.values.flatMap { $0 }.filter { !["paragraph", "header", "quote", "section", "spoiler_block"].contains($0.type) }.flatMap(dtextAnchors)
}

/// A zero-impact marker lets an embedded reader use its actual native ancestor
/// scroll view; the reader does not introduce a competing vertical scroll view.
@MainActor final class DTextAnchorRegistry {
    private final class WeakMarker { weak var view: UIView?; init(_ view: UIView) { self.view = view } }
    private var targets: [String: WeakMarker] = [:]
    private weak var documentRoot: UIView?
    private var pending: String?
    func register(_ view: UIView, names: [String], documentRoot: Bool = false) {
        if documentRoot { self.documentRoot = view }
        names.forEach { targets[dtextNormalizeAnchor($0)] = WeakMarker(view) }
    }
    func request(_ name: String) {
        pending = dtextNormalizeAnchor(name.removingPercentEncoding ?? name)
        fulfillPending()
    }
    func fulfillPending() {
        guard let pending, let view = pending == "top" ? documentRoot : targets[pending]?.view,
              view.window != nil else { return }
        var ancestor = view.superview
        var nearestScroll: UIScrollView?
        while let current = ancestor {
            if let scroll = current as? UIScrollView {
                if pending == "top" {
                    if nearestScroll == nil, scroll.isScrollEnabled { nearestScroll = scroll }
                    // A Preview can expand its inner ScrollView to fit a Form
                    // row. In that layout the outer Form owns vertical motion.
                    let height = scroll.contentSize.height + scroll.adjustedContentInset.top + scroll.adjustedContentInset.bottom
                    if scroll.isScrollEnabled, height > scroll.bounds.height + 0.5 {
                        scrollToTop(scroll)
                        return
                    }
                } else if scroll.isScrollEnabled {
                    // A folded post description sits in a fixed scroll view; the page scrolls instead.
                    let rect = view.convert(view.bounds, to: scroll).insetBy(dx: 0, dy: -12)
                    scroll.scrollRectToVisible(rect, animated: !UIAccessibility.isReduceMotionEnabled)
                    self.pending = nil
                    return
                }
            }
            ancestor = current.superview
        }
        if pending == "top", let nearestScroll { scrollToTop(nearestScroll) }
    }
    private func scrollToTop(_ scroll: UIScrollView) {
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: -scroll.adjustedContentInset.top),
                                animated: !UIAccessibility.isReduceMotionEnabled)
        pending = nil
    }
}
private struct DTextAnchorMarker: UIViewRepresentable {
    let names: [String]
    let registry: DTextAnchorRegistry
    var documentRoot = false
    func makeUIView(context: Context) -> DTextAnchorUIView {
        let view = DTextAnchorUIView()
        view.onLayout = { [weak registry] in registry?.fulfillPending() }
        registry.register(view, names: names, documentRoot: documentRoot)
        return view
    }
    func updateUIView(_ view: DTextAnchorUIView, context: Context) { registry.register(view, names: names, documentRoot: documentRoot) }
}
private final class DTextAnchorUIView: UIView {
    var onLayout: (() -> Void)?
    override func layoutSubviews() { super.layoutSubviews(); onLayout?() }
}
private func dtextNormalizeAnchor(_ value: String) -> String { value.lowercased().replacingOccurrences(of: " ", with: "_") }
private func dtextAnchorPaths(_ nodes: [DTextNode], prefix: String = "root", parents: [String] = []) -> [String: [String]] {
    var result: [String: [String]] = [:]
    for (index, node) in nodes.enumerated() {
        let path = "\(prefix)/\(index)"
        dtextAnchors(node).forEach { result[dtextNormalizeAnchor($0)] = parents }
        let ancestors = ["section", "spoiler_block"].contains(node.type) ? parents + [path] : parents
        result.merge(dtextAnchorPaths(node.children, prefix: path, parents: ancestors)) { _, new in new }
    }
    return result
}
private func dtextInitiallyExpanded(_ nodes: [DTextNode], prefix: String = "root") -> Set<String> {
    var result: Set<String> = []
    for (index, node) in nodes.enumerated() {
        let path = "\(prefix)/\(index)"
        if node.flags["expanded"] == true { result.insert(path) }
        result.formUnion(dtextInitiallyExpanded(node.children, prefix: path))
    }
    return result
}
