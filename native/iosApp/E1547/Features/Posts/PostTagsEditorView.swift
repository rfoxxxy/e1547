import SwiftUI

struct NativeTagPreview: Sendable, Equatable, Identifiable {
    let tagID: Int64?
    let name: String
    let category: Int?
    let count: Int?
    let implies: [String]
    let alias: String?
    let resolved: String?
    var id: String { name }
    var displayName: String { alias ?? resolved ?? name }
}

struct PostTagsEditorView: View {
    @Binding var tags: String
    let session: AccountSession
    @State private var preview = false
    @State private var input = DTextInputState()
    @State private var token = ""
    @State private var suggestions: [PostTag] = []
    @State private var records: [String: NativeTagPreview] = [:]
    @State private var error: NativeAPIError?
    @State private var loading = false
    @State private var focused = false
    private var names: [String] { tags.split(whereSeparator: \.isWhitespace).map(String.init) }
    private var previewRecords: [NativeTagPreview] {
        var seen = Set<String>()
        var result = names.filter { seen.insert($0).inserted }.map {
            records[$0] ?? NativeTagPreview(tagID: nil, name: $0, category: nil, count: nil, implies: [], alias: nil, resolved: nil)
        }
        for name in result.flatMap(\.implies) where seen.insert(name).inserted {
            if let record = records[name] { result.append(record) }
        }
        return result
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("post.tags.mode", selection: $preview) {
                Text("action.edit").tag(false); Text("post.edit.preview").tag(true)
            }.pickerStyle(.segmented)
            if preview {
                if loading { ProgressView("post.tags.loading") }
                if let error { Text(error.message).foregroundStyle(.secondary) }
                ForEach(previewRecords) { tag in
                    HStack {
                        TagCategoryStripe(category: TagCategory(id: tag.category))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tag.displayName.replacingOccurrences(of: "_", with: " "))
                            if tag.displayName != tag.name { Text(tag.name).font(.caption).foregroundStyle(.secondary) }
                            if !tag.implies.isEmpty { Text("post.tags.implies \(tag.implies.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        status(tag).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                NativeDTextInput(text: $tags, state: input,
                    accessibilityLabel: String(localized: "post.tags"), accessibilityIdentifier: "post.edit.tags",
                    lineLimits: 3...12, capitalization: .some(.none), correction: .no,
                    onEditingChanged: { focused = $0 },
                    onSnapshotChanged: { snapshot in
                        token = SearchExpression(raw: snapshot.text).activeToken(cursorUTF16: NSMaxRange(snapshot.selection)).search
                    })
                if focused {
                    ForEach(suggestions) { tag in
                        Button {
                            let current = input.prepareForFormatting(fallback: tags)
                            let result = SearchExpression(raw: current.text).completing(tag.name, cursorUTF16: NSMaxRange(current.selection))
                            input.select(text: result.text, range: NSRange(location: result.cursorUTF16, length: 0))
                            tags = result.text
                            suggestions = []
                        } label: {
                            HStack { TagCategoryStripe(category: TagCategory(id: tag.category)); Text(tag.name); Spacer(); Text(tag.count.formatted(.number.notation(.compactName))).foregroundStyle(.secondary) }
                        }.buttonStyle(.borderless)
                    }
                }
            }
        }
        .onChange(of: preview) { if preview { focused = false } }
        .onChange(of: session.generation) { records = [:]; suggestions = []; error = nil }
        .task(id: "\(token)-\(focused)-\(preview)-\(session.generation)") {
            guard !preview, focused, !token.isEmpty, let api = session.api else { suggestions = []; return }
            let generation = session.generation, token = token
            do {
                try await Task.sleep(for: .milliseconds(200))
                let values = try await api.autocomplete(token)
                guard !Task.isCancelled, session.generation == generation else { return }
                suggestions = values
            } catch { if !Task.isCancelled { suggestions = [] } }
        }
        .task(id: "\(tags)-\(preview)-\(session.generation)") {
            guard preview, let api = session.api else { return }
            let missing = names.filter { records[$0] == nil }
            guard !missing.isEmpty else { return }
            let generation = session.generation
            loading = true; error = nil
            defer { if session.generation == generation { loading = false } }
            do {
                let values = try await api.previewTags(missing.joined(separator: " "))
                guard !Task.isCancelled, session.generation == generation else { return }
                for value in values { records[value.name] = value }
            } catch { if !Task.isCancelled, session.generation == generation { self.error = error as? NativeAPIError ?? .transport } }
        }
    }
    @ViewBuilder private func status(_ tag: NativeTagPreview) -> some View {
        if tag.tagID == nil { Text("post.tags.new") }
        else if tag.category == 6 { Text("post.tags.invalid") }
        else if tag.count == 0 { Text("post.tags.empty") }
        else if tag.count == 1 && tag.category == 0 { Text("post.tags.underused") }
        else if let count = tag.count { Text(count.formatted(.number.notation(.compactName))) }
    }
}
