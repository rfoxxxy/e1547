import SwiftUI
import UniformTypeIdentifiers
import Observation

struct ExportedOriginal: Identifiable { let id = UUID(); let url: URL }

@MainActor @Observable final class OriginalExportCoordinator {
    private(set) var downloading = false
    var failed = false
    var exported: ExportedOriginal?
    private var task: Task<Void, Never>?
    private var temporaryURL: URL?
    private var generation = UUID()

    func start(post: Post, context: MediaRequestContext) {
        guard !downloading, exported == nil, !post.isDeleted, let url = post.fileURL else { return }
        downloading = true; failed = false
        let generation = generation
        task = Task {
            defer { if self.generation == generation { self.downloading = false } }
            do {
                let result = try await OriginalFileTransfer.download(url: url, filename: "\(post.id).\(post.fileExtension)", context: context)
                guard !Task.isCancelled, self.generation == generation else {
                    try? FileManager.default.removeItem(at: result.deletingLastPathComponent()); return
                }
                temporaryURL = result; exported = ExportedOriginal(url: result)
            } catch is CancellationError { }
            catch { if self.generation == generation { failed = true } }
        }
    }
    func cancelPending() { generation = UUID(); task?.cancel(); task = nil; downloading = false }
    func reset() { generation = UUID(); cancelPending(); exported = nil; cleanup(); failed = false }
    func cleanup() {
        if let temporaryURL { try? FileManager.default.removeItem(at: temporaryURL.deletingLastPathComponent()) }
        temporaryURL = nil
    }
}

private struct OriginalExportPresentation: ViewModifier {
    @Bindable var coordinator: OriginalExportCoordinator
    let identityGeneration: UUID?
    func body(content: Content) -> some View {
        content
            .sheet(item: $coordinator.exported, onDismiss: coordinator.cleanup) { file in
                DocumentExportView(url: file.url) { coordinator.exported = nil }
            }
            .alert("media.export.failed", isPresented: $coordinator.failed) { Button("action.ok", role: .cancel) {} }
            .onChange(of: identityGeneration) { coordinator.reset() }
            .onDisappear { coordinator.cancelPending() }
    }
}
extension View {
    func originalExportPresentation(_ coordinator: OriginalExportCoordinator, identityGeneration: UUID? = nil) -> some View {
        modifier(OriginalExportPresentation(coordinator: coordinator, identityGeneration: identityGeneration))
    }
}

struct DownloadOriginalButton: View {
    let post: Post
    let context: MediaRequestContext
    var blocked = false
    @State private var coordinator = OriginalExportCoordinator()
    var body: some View {
        Group {
            if post.fileURL != nil {
                Button {
                    guard !blocked, !post.isDeleted else { return }
                    coordinator.start(post: post, context: context)
                } label: {
                    if coordinator.downloading { ProgressView("media.download.progress") }
                    else { Label("media.download.original", systemImage: "square.and.arrow.down") }
                }.disabled(coordinator.downloading || blocked || post.isDeleted)
            }
        }.originalExportPresentation(coordinator)
            .onChange(of: blocked) { if blocked { coordinator.reset() } }
    }
}

enum OriginalFileTransfer {
    static func download(url: URL, filename: String, context: MediaRequestContext) async throws -> URL {
        guard let request = context.apply(to: URLRequest(url: url)) else { throw NativeAPIError.validation }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.httpShouldSetCookies = false; config.urlCredentialStorage = nil; config.urlCache = nil
        let delegate = ScopedDownloadDelegate(context: context)
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (temporary, response) = try await session.download(for: request)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse, (200...299).contains(response.statusCode) else { throw NativeAPIError.transport }
        return try await Task.detached {
            let directory = FileManager.default.temporaryDirectory.appending(path: "e1547-export-" + UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let safeName = filename.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\\", with: "_")
            let destination = directory.appending(path: safeName)
            do { try FileManager.default.copyItem(at: temporary, to: destination); return destination }
            catch { try? FileManager.default.removeItem(at: directory); throw error }
        }.value
    }
}

private final class ScopedDownloadDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let context: MediaRequestContext
    init(context: MediaRequestContext) { self.context = context }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(context.apply(to: request))
    }
}

private struct DocumentExportView: UIViewControllerRepresentable {
    let url: URL
    let onFinish: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onFinish: () -> Void
        init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onFinish() }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onFinish() }
    }
}
