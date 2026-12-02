import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct NativeBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw BackupError.invalid }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
struct BackupView: View {
    let session: AccountSession
    @State private var exporting = false
    @State private var importing = false
    @State private var document: NativeBackupDocument?
    @State private var preview: NativeBackup?
    @State private var restoring = false
    @State private var restored = false
    @State private var error: BackupError?
    @State private var currentCounts: [Int] = []
    @State private var databaseSize = DatabaseSizeModel()
    private var store: IdentityStore { session.identityStore }
    var body: some View {
        Form {
            Section {
                LabeledContent("backup.databaseSize") {
                    switch databaseSize.state {
                    case .calculating: ProgressView("storage.calculating")
                    case .measured(let bytes): Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                    case .unavailable: Text("storage.unavailable")
                    }
                }
                if databaseSize.state == .unavailable {
                    Button("action.retry") { Task { await measure() } }
                }
                Button("backup.export", action: export)
                Button("backup.import") { importing = true }
            } footer: { Text("backup.scope") }
            if let preview {
                Section {
                    Text(preview.createdAt, format: .dateTime.day().month().year().hour().minute())
                    counts(preview)
                    ForEach(preview.identities, id: \.id) { identity in
                        VStack(alignment: .leading) {
                            Text(identity.username ?? String(localized: "identity.guest")).font(.headline)
                            Text(identity.host).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                    Text("backup.replaceWarning").foregroundStyle(.secondary)
                    Text("backup.signInAgain").foregroundStyle(.secondary)
                    Button("action.cancel") { self.preview = nil }
                } header: { Text("backup.preview") }
            }
            if let error { Text(error.message).foregroundStyle(.secondary) }
            if restored { Label("backup.restored", systemImage: "checkmark.circle") }
        }
        .disabled(restoring)
        .navigationTitle("backup.title")
        .localSelectionBar(visible: preview != nil) {
            if preview != nil {
                FlowActionButton(title: restoring ? "backup.restoring" : "backup.restore", action: restore).disabled(restoring)
            }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "e1547-backup") { result in
            if case .failure = result { error = .storage }
            document = nil
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get(), scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                preview = try NativeBackup.decode(Data(contentsOf: url)); error = nil; restored = false
                currentCounts = try countsOfStore()
            } catch let failure as CocoaError where failure.code == .userCancelled { }
            catch { self.error = error as? BackupError ?? .storage }
        }
        .task { await measure() }
    }
    @ViewBuilder private func counts(_ value: NativeBackup) -> some View {
        let incoming = [value.identities.count, value.follows.count, value.history.count, value.tasks.count]
        let titles: [LocalizedStringKey] = ["backup.identities", "backup.follows", "backup.history", "backup.tasks"]
        ForEach(Array(titles.indices), id: \.self) { index in
            LabeledContent(titles[index]) { Text("backup.countChange \(currentCounts.indices.contains(index) ? currentCounts[index] : 0) \(incoming[index])") }
        }
    }
    private func countsOfStore() throws -> [Int] {
        let context = ModelContext(store.persistence)
        return [try context.fetchCount(FetchDescriptor<IdentityRecord>()), try context.fetchCount(FetchDescriptor<SavedExpressionRecord>()),
                try context.fetchCount(FetchDescriptor<HistoryRecord>()), try context.fetchCount(FetchDescriptor<NativeTaskRecord>())]
    }
    private func measure() async {
        let urls = store.persistence.configurations.filter { !$0.isStoredInMemoryOnly }.map(\.url)
        await databaseSize.measure(storeURLs: urls)
    }
    private func export() {
        do {
            document = NativeBackupDocument(data: try NativeBackupService.snapshot(store: store).encoded())
            exporting = true; error = nil
            store.recordDiagnostic(source: "backup", event: "backup.export.prepared")
        } catch { self.error = error as? BackupError ?? .storage }
    }
    private func restore() {
        guard let preview, !restoring else { return }
        restoring = true; error = nil
        Task {
            do { try await NativeBackupService.restore(preview, store: store, session: session); self.preview = nil; restored = true; await measure() }
            catch is CancellationError { error = .cancelled }
            catch { self.error = error as? BackupError ?? .storage }
            restoring = false
        }
    }
}
