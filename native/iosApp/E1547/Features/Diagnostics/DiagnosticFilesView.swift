import SwiftUI
import Observation

@MainActor @Observable final class DiagnosticFilesModel {
    let diagnostics: NativeDiagnostics
    private(set) var files: [NativeDiagnosticFile] = []
    private(set) var loading = true
    private(set) var deleting = false
    var selection: Set<String> = []
    var pendingDeletion: [NativeDiagnosticFile] = []
    var failed = false

    init(diagnostics: NativeDiagnostics) { self.diagnostics = diagnostics }

    func selectAll() { selection = Set(files.map(\.id)) }
    var allSelected: Bool { !files.isEmpty && files.allSatisfy { selection.contains($0.id) } }
    func toggleAll() {
        if allSelected { selection.removeAll() }
        else { selectAll() }
    }
    func requestDeletion(_ file: NativeDiagnosticFile) { pendingDeletion = [file] }
    func requestSelectedDeletion() { pendingDeletion = files.filter { selection.contains($0.id) } }

    func reload() async {
        loading = true
        defer { loading = false }
        do { try await diagnostics.flush() } catch { failed = true }
        do {
            files = try await diagnostics.savedFiles()
            selection.formIntersection(Set(files.map(\.id)))
        } catch { failed = true }
    }

    func delete(_ confirmedFiles: [NativeDiagnosticFile], onDelete: (NativeDiagnosticFile) -> Void) async {
        guard !deleting, !confirmedFiles.isEmpty else { return }
        deleting = true; pendingDeletion = []
        defer { deleting = false }
        // Confirmation captures a value snapshot. Later selection changes must
        // neither retarget the action nor add unconfirmed files to this batch.
        for file in confirmedFiles {
            do {
                try await diagnostics.delete(file)
                selection.remove(file.id)
                onDelete(file)
            } catch { failed = true }
        }
        await reload()
    }
}

struct DiagnosticFilesView: View {
    let onSelect: (NativeDiagnosticFile?) -> Void
    let onDelete: (NativeDiagnosticFile) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var model: DiagnosticFilesModel
    @State private var editMode = EditMode.inactive

    init(diagnostics: NativeDiagnostics, onSelect: @escaping (NativeDiagnosticFile?) -> Void,
         onDelete: @escaping (NativeDiagnosticFile) -> Void = { _ in }) {
        _model = State(initialValue: DiagnosticFilesModel(diagnostics: diagnostics))
        self.onSelect = onSelect; self.onDelete = onDelete
    }

    var body: some View {
        List(selection: $model.selection) {
            Button {
                onSelect(nil); dismiss()
            } label: { Label("diagnostics.live", systemImage: "waveform.path") }
                .disabled(editMode == .active)
            Section("diagnostics.saved") {
                ForEach(model.files) { file in
                    Group {
                        if editMode == .active { fileLabel(file) }
                        else {
                            Button {
                                onSelect(file); dismiss()
                            } label: { fileLabel(file) }
                        }
                    }
                    .tag(file.id)
                    .swipeActions {
                        Button("action.delete", role: .destructive) { model.requestDeletion(file) }
                    }
                    .contextMenu {
                        Button("action.delete", systemImage: "trash", role: .destructive) { model.requestDeletion(file) }
                    }
                }
                if model.files.isEmpty, !model.loading { Text("diagnostics.files.empty").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("diagnostics.files")
        .disabled(model.deleting)
        .overlay { if model.loading { ProgressView("diagnostics.loading") } }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if editMode == .active {
                    Button(LocalizedStringKey(model.allSelected ? "diagnostics.files.deselectAll" : "diagnostics.files.selectAll")) { model.toggleAll() }
                        .disabled(model.files.isEmpty || model.deleting)
                } else { Button("action.done") { dismiss() }.disabled(model.deleting) }
            }
            ToolbarItem(placement: .topBarTrailing) {
                EditButton().disabled(model.deleting || (editMode != .active && (model.files.isEmpty || model.loading)))
            }
        }
        .localSelectionBar(visible: editMode == .active) {
            VStack(spacing: 8) {
                Text("diagnostics.files.selected \(model.selection.count)").font(.caption).foregroundStyle(.secondary)
                FlowActionButton(title: "diagnostics.files.deleteSelected", primary: false) { model.requestSelectedDeletion() }
                    .disabled(model.selection.isEmpty || model.deleting)
            }
        }
        .environment(\.editMode, $editMode)
        .onChange(of: editMode) { if editMode != .active { model.selection.removeAll() } }
        .refreshable { await model.reload() }
        .task { await model.reload() }
        .confirmationDialog(deletionTitle, isPresented: Binding(
            get: { !model.pendingDeletion.isEmpty }, set: { if !$0 { model.pendingDeletion = [] } }), titleVisibility: .visible) {
            if !model.pendingDeletion.isEmpty {
                let confirmedFiles = model.pendingDeletion
                Button("action.delete", role: .destructive) {
                    Task { await model.delete(confirmedFiles, onDelete: onDelete) }
                }
            }
            Button("action.cancel", role: .cancel) { model.pendingDeletion = [] }
        } message: {
            if model.pendingDeletion.count == 1 { Text("diagnostics.delete.message") }
            else { Text("diagnostics.delete.selected.message") }
        }
        .alert("diagnostics.failed", isPresented: $model.failed) { Button("action.ok", role: .cancel) {} }
    }

    private var deletionTitle: Text {
        if model.pendingDeletion.count == 1 { Text("diagnostics.delete.title") }
        else { Text("diagnostics.delete.selected.title \(model.pendingDeletion.count)") }
    }

    private func fileLabel(_ file: NativeDiagnosticFile) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(file.createdAt, format: .dateTime)
            HStack {
                Text(verbatim: ByteCountFormatter.string(fromByteCount: file.byteCount, countStyle: .file))
                if file.isCurrent { Text("diagnostics.current") }
            }.font(.caption).foregroundStyle(.secondary)
        }
    }
}
