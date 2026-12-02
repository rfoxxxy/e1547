import SwiftUI

/// A borrowed draft binding survives Write/Preview switches and failed submits.
/// The enclosing comment/post form owns submission and persistence.
struct DTextEditor: View {
    @Binding var text: String
    let onOpenLink: (URL) -> Void
    @State private var preview = false
    @State private var input = DTextInputState()
    @State private var showingLink = false
    @State private var linkURL = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(selection: $preview) {
                Text("markup.write", tableName: "Markup").tag(false)
                Text("markup.preview", tableName: "Markup").tag(true)
            } label: { Text("markup.mode", tableName: "Markup") }
                .pickerStyle(.segmented)
            if preview {
                ScrollView {
                    if text.isEmpty { Text("markup.placeholder", tableName: "Markup").foregroundStyle(.secondary) }
                    else { DTextView(text: text, onOpenLink: onOpenLink) }
                }.frame(minHeight: 180)
            } else {
                NativeDTextInput(text: $text, state: input)
                    .frame(minHeight: 180)
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        formatButton(.init("markup.bold", table: "Markup"), symbol: "bold", tag: "b")
                        formatButton(.init("markup.italic", table: "Markup"), symbol: "italic", tag: "i")
                        formatButton(.init("markup.underline", table: "Markup"), symbol: "underline", tag: "u")
                        formatButton(.init("markup.strike", table: "Markup"), symbol: "strikethrough", tag: "s")
                        formatButton(.init("markup.quote", table: "Markup"), symbol: "quote.opening", tag: "quote")
                        formatButton(.init("markup.spoiler", table: "Markup"), symbol: "eye.slash", tag: "spoiler")
                        formatButton(.init("markup.code", table: "Markup"), symbol: "chevron.left.forwardslash.chevron.right", tag: "code")
                        Button { showingLink = true } label: {
                            Label { Text("markup.link", tableName: "Markup") } icon: { Image(systemName: "link") }
                        }.labelStyle(.iconOnly).buttonStyle(.borderless).padding(8)
                    }
                }.scrollIndicators(.hidden)
            }
        }
        .alert(Text("markup.link", tableName: "Markup"), isPresented: $showingLink) {
            TextField(String(localized: "markup.link.url", table: "Markup"), text: $linkURL)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button { insertLink() } label: { Text("markup.insert", tableName: "Markup") }.disabled(linkURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button(role: .cancel) {} label: { Text("markup.cancel", tableName: "Markup") }
        }
    }

    private func formatButton(_ title: LocalizedStringResource, symbol: String, tag: String) -> some View {
        Button { replace(opening: "[\(tag)]", closing: "[/\(tag)]") } label: {
            Label { Text(title) } icon: { Image(systemName: symbol) }
        }.labelStyle(.iconOnly).buttonStyle(.borderless).padding(8)
    }
    private func replace(opening: String, closing: String, emptyText: String = "") {
        let current = input.prepareForFormatting(fallback: text)
        let result = DTextEditing.enclose(current.text, selection: current.selection, opening: opening, closing: closing, emptyText: emptyText)
        input.select(text: result.text, range: NSRange(location: result.cursorUTF16, length: 0))
        text = result.text
    }
    private func insertLink() {
        let url = linkURL.trimmingCharacters(in: .whitespacesAndNewlines)
        replace(opening: "\"", closing: "\":[\(url)]", emptyText: url)
        linkURL = ""
    }
}
