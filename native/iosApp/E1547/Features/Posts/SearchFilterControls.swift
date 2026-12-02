import SwiftUI

struct SearchFilterControls: View {
    @Binding var expression: String
    @State private var range: RangeFilter?
    private struct RangeFilter: Identifiable { let id: String; let title: LocalizedStringKey }
    var body: some View {
        Section("search.filters") {
            options("search.order", key: "order", values: [
                ("", "filter.default"), ("new", "search.order.new"), ("score", "search.order.score"),
                ("favcount", "search.order.favorites"), ("rank", "route.hot"), ("random", "search.order.random")])
            options("search.rating", key: "rating", values: [("", "filter.all"), ("s", "rating.s"), ("q", "rating.q"), ("e", "rating.e")])
            rangeButton("search.score", key: "score")
            rangeButton("search.favoriteCount", key: "favcount")
            options("search.date", key: "date", values: [("", "filter.all"), ("day", "search.date.day"),
                ("week", "search.date.week"), ("month", "search.date.month"), ("year", "search.date.year")])
            options("search.status", key: "status", values: [("", "filter.default"), ("active", "status.active"),
                ("pending", "status.pending"), ("deleted", "status.deleted"), ("flagged", "status.flagged"), ("any", "filter.all")])
            TextField("search.pool", text: filter("pool")).keyboardType(.numbersAndPunctuation)
            boolean("search.inPool", key: "inpool")
            boolean("search.isParent", key: "isparent")
            boolean("search.isChild", key: "ischild")
        }
        .sheet(item: $range) { item in
            SearchRangeEditor(title: item.title, value: filter(item.id))
        }
    }
    private func filter(_ key: String) -> Binding<String> {
        Binding(get: { SearchExpression(raw: expression).value(for: key) },
                set: { expression = SearchExpression(raw: expression).setting(key, to: $0).raw })
    }
    private func options(_ title: LocalizedStringKey, key: String, values: [(String, LocalizedStringKey)]) -> some View {
        let value = SearchExpression(raw: expression).value(for: key)
        return Picker(title, selection: filter(key)) {
            ForEach(values.indices, id: \.self) { index in Text(values[index].1).tag(values[index].0) }
            // Preserve server-supported expressions outside the convenient presets.
            if !values.contains(where: { $0.0 == value }) { Text(value).tag(value) }
        }
    }
    private func boolean(_ title: LocalizedStringKey, key: String) -> some View {
        options(title, key: key, values: [("", "filter.all"), ("true", "filter.yes"), ("false", "filter.no")])
    }
    private func rangeButton(_ title: LocalizedStringKey, key: String) -> some View {
        Button { range = RangeFilter(id: key, title: title) } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                let value = SearchExpression(raw: expression).value(for: key)
                if value.isEmpty { Text("filter.all").foregroundStyle(.secondary) }
                else { Text(value).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
    }
}

/// Native numeric entry retains values beyond the convenience slider's range.
/// Opening and cancelling this editor never normalizes the original query.
private struct SearchRangeEditor: View {
    @Environment(\.dismiss) private var dismiss
    let title: LocalizedStringKey
    @Binding var value: String
    @State private var mode: SearchNumberRange.Mode
    @State private var first: String
    @State private var second: String
    init(title: LocalizedStringKey, value: Binding<String>) {
        self.title = title; _value = value
        let parsed = SearchNumberRange(raw: value.wrappedValue)
        _mode = State(initialValue: parsed.mode)
        _first = State(initialValue: parsed.first)
        _second = State(initialValue: parsed.second)
    }
    private var result: String? { SearchNumberRange(mode: mode, first: first, second: second).expression }
    var body: some View {
        NavigationStack {
            Form {
                Picker("search.range.comparison", selection: $mode) {
                    ForEach(SearchNumberRange.Mode.allCases) { Text($0.title).tag($0) }
                }
                Section {
                    TextField(mode == .between ? "search.range.minimum" : "search.range.value", text: $first)
                        .keyboardType(.numbersAndPunctuation)
                    slider($first, label: mode == .between ? "search.range.minimum" : "search.range.value")
                    if mode == .between {
                        TextField("search.range.maximum", text: $second).keyboardType(.numbersAndPunctuation)
                        slider($second, label: "search.range.maximum")
                    }
                } footer: {
                    if result == nil { Text("search.range.invalid") }
                }
                Button("search.range.clear", role: .destructive) { value = ""; dismiss() }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("action.cancel") { dismiss() } } }
            .flowFooter {
                FlowActionButton(title: "action.apply") { if let result { value = result; dismiss() } }
                    .disabled(result == nil)
            }
        }
    }
    private func slider(_ text: Binding<String>, label: LocalizedStringKey) -> some View {
        Slider(value: Binding(get: { min(100, max(0, Double(text.wrappedValue) ?? 0)) },
                              set: { text.wrappedValue = String(Int($0)) }), in: 0...100, step: 10)
            .accessibilityLabel(label)
    }
}

struct SearchNumberRange: Equatable {
    enum Mode: String, CaseIterable, Identifiable {
        case exact, atMost, atLeast, between
        var id: String { rawValue }
        var title: LocalizedStringKey { LocalizedStringKey("search.range." + rawValue) }
    }
    var mode: Mode
    var first: String
    var second: String
    init(mode: Mode, first: String, second: String) { self.mode = mode; self.first = first; self.second = second }
    init(raw: String) {
        let raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.contains("..") {
            let bounds = raw.components(separatedBy: "..")
            if bounds.count == 2, bounds[0].isEmpty { mode = .atMost; first = bounds[1]; second = "" }
            else if bounds.count == 2, bounds[1].isEmpty { mode = .atLeast; first = bounds[0]; second = "" }
            else { mode = .between; first = bounds.first ?? ""; second = bounds.last ?? "" }
        } else if raw.hasPrefix("<=") || raw.hasPrefix("=<") { mode = .atMost; first = String(raw.dropFirst(2)); second = "" }
        else if raw.hasPrefix(">=") || raw.hasPrefix("=>") { mode = .atLeast; first = String(raw.dropFirst(2)); second = "" }
        else if raw.hasPrefix("<"), let number = Int64(raw.dropFirst()), number > Int64.min { mode = .atMost; first = String(number - 1); second = "" }
        else if raw.hasPrefix(">"), let number = Int64(raw.dropFirst()), number < Int64.max { mode = .atLeast; first = String(number + 1); second = "" }
        else { mode = raw.isEmpty ? .atLeast : .exact; first = raw.isEmpty ? "20" : raw; second = "100" }
    }
    var expression: String? {
        guard let lower = Int64(first.trimmingCharacters(in: .whitespaces)) else { return nil }
        switch mode {
        case .exact: return String(lower)
        case .atMost: return "<=\(lower)"
        case .atLeast: return ">=\(lower)"
        case .between:
            guard let upper = Int64(second.trimmingCharacters(in: .whitespaces)), upper >= lower else { return nil }
            return "\(lower)..\(upper)"
        }
    }
}
