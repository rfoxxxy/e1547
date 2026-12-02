import SwiftUI
import UIKit

struct DiagnosticsView: View {
    @State private var model: DiagnosticsModel
    @State private var showingFiles = false
    @State private var isAtNewest = true
    @State private var editMode = EditMode.inactive
    @State private var userScrolled = false

    init(diagnostics: NativeDiagnostics) {
        _model = State(initialValue: DiagnosticsModel(diagnostics: diagnostics))
    }

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: $model.selection) {
                if model.persistenceFailed {
                    Section { Label("diagnostics.persistence.failed", systemImage: "exclamationmark.triangle") }
                }
                if model.canLoadEarlier {
                    Button {
                        Task { await model.loadEarlier() }
                    } label: {
                        if model.loadingEarlier { ProgressView("diagnostics.earlier.loading") }
                        else { Label("diagnostics.earlier", systemImage: "arrow.up") }
                    }.disabled(model.loadingEarlier)
                }
                ForEach(model.visibleEntries) { entry in
                    NavigationLink {
                        DiagnosticEntryView(entry: entry)
                    } label: {
                        DiagnosticEntryRow(entry: entry)
                    }
                    .tag(entry.id)
                    .id(entry.id)
                    .contextMenu {
                        Button("action.copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = entry.text }
                    }
                }
            }
            .accessibilityIdentifier("diagnostics.list")
            .overlay {
                if model.loading { ProgressView("diagnostics.loading") }
                else if model.visibleEntries.isEmpty {
                    ContentUnavailableView("diagnostics.empty", systemImage: "doc.text.magnifyingglass",
                        description: Text("diagnostics.empty.description"))
                }
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.visibleRect.maxY >= geometry.contentSize.height - 4
            } action: { _, newest in isAtNewest = newest }
            .onScrollPhaseChange { _, phase in
                if phase == .tracking || phase == .interacting { userScrolled = true; model.pauseFollowing() }
                if phase == .idle, userScrolled {
                    userScrolled = false
                    if isAtNewest, model.selection.isEmpty, editMode != .active { Task { await model.showNewest() } }
                }
            }
            .onChange(of: model.visibleEntries.last?.id) { _, newest in
                if model.followingNewest, let newest { proxy.scrollTo(newest, anchor: .bottom) }
            }
            .onChange(of: model.scrollRevision) {
                if let newest = model.visibleEntries.last?.id { proxy.scrollTo(newest, anchor: .bottom) }
            }
        }
        .navigationTitle(model.selectedFile == nil ? Text("diagnostics.live") : Text("diagnostics.saved"))
        .searchable(text: $model.query, prompt: Text("diagnostics.search"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton().disabled(model.visibleEntries.isEmpty) }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("diagnostics.files", systemImage: "folder") { showingFiles = true }
                    if model.selectedFile != nil {
                        Button("diagnostics.live", systemImage: "waveform.path") { model.select(nil) }
                    }
                    Picker("diagnostics.level", selection: $model.minimumLevel) {
                        ForEach(NativeDiagnosticLevel.allCases, id: \.self) { level in Text(verbatim: level.name).tag(level) }
                    }
                    Divider()
                    Button {
                        let entries = model.shareEntries
                        Task {
                            let text = await model.diagnostics.copyText(entries)
                            UIPasteboard.general.string = text
                        }
                    } label: {
                        if model.selection.isEmpty { Label("diagnostics.copy.loaded", systemImage: "doc.on.doc") }
                        else { Label("diagnostics.copy.selected", systemImage: "doc.on.doc") }
                    }.disabled(model.shareEntries.isEmpty)
                    Button {
                        Task { await model.export() }
                    } label: {
                        if model.selection.isEmpty { Label("diagnostics.export.loaded", systemImage: "square.and.arrow.up") }
                        else { Label("diagnostics.export.selected", systemImage: "square.and.arrow.up") }
                    }.disabled(model.shareEntries.isEmpty || model.exporting)
                } label: { Label("diagnostics.actions", systemImage: "ellipsis.circle") }
            }
        }
        .localSelectionBar(visible: !model.followingNewest) {
                FlowActionButton(title: LocalizedStringKey(model.hasNewEntries ? "diagnostics.newest.new" : "diagnostics.newest"), primary: false) {
                    editMode = .inactive
                    Task { await model.showNewest() }
                }
                .accessibilityIdentifier("diagnostics.newest")
        }
        .task { await model.observeLive() }
        .task(id: model.sourceGeneration) { await model.observeSaved() }
        .environment(\.editMode, $editMode)
        .onChange(of: editMode) { if editMode == .active { model.pauseFollowing() } }
        .sheet(isPresented: $showingFiles) {
            NavigationStack {
                DiagnosticFilesView(diagnostics: model.diagnostics, onSelect: { file in
                    editMode = .inactive
                    model.select(file)
                }, onDelete: { file in if model.selectedFile?.id == file.id { model.select(nil) } })
            }
        }
        .sheet(item: $model.exported, onDismiss: model.finishExport) { exported in
            DiagnosticsExportSheet(url: exported.url)
        }
        .alert("diagnostics.failed", isPresented: $model.failed) {
            Button("action.ok", role: .cancel) {}
            Button("action.retry") { model.select(model.selectedFile) }
        }
    }
}

private struct DiagnosticEntryRow: View {
    let entry: NativeDiagnosticEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.timestamp, format: .dateTime.hour().minute().second())
                Text(verbatim: entry.level.name).fontWeight(.semibold)
                    .foregroundStyle(entry.level >= .warning ? Color.orange : Color.secondary)
                Text(verbatim: entry.source).lineLimit(1)
            }.font(.caption.monospaced()).foregroundStyle(.secondary)
            Text(verbatim: entry.event).lineLimit(3)
            if let error = entry.error { Text(verbatim: error).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
        }.padding(.vertical, 3)
    }
}

private struct DiagnosticEntryView: View {
    let entry: NativeDiagnosticEntry
    var body: some View {
        List {
            Section {
                LabeledContent("diagnostics.time") { Text(entry.timestamp, format: .dateTime) }
                LabeledContent("diagnostics.source") { Text(verbatim: entry.source) }
                LabeledContent("diagnostics.level") { Text(verbatim: entry.level.name) }
            }
            Section("diagnostics.entry") { Text(verbatim: entry.text).font(.callout.monospaced()).textSelection(.enabled) }
        }
        .navigationTitle("diagnostics.entry")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("action.copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = entry.text }
            }
        }
    }
}

private struct DiagnosticsExportSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
