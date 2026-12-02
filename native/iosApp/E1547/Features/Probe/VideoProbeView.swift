import AVKit
import SwiftUI
import UniformTypeIdentifiers

struct OriginalMediaDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct VideoProbeView: View {
    let unsupported: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = MediaProbePlayer()
    @State private var exportDocument: OriginalMediaDocument?
    @State private var exporting = false
    @State private var exportFailed = false

    private var originalURL: URL? { Bundle.main.url(forResource: "sample.webm", withExtension: nil, subdirectory: "media") }
    private var variants: [NativeMediaVariant] {
        guard let originalURL else { return [] }
        var result = [NativeMediaVariant(url: originalURL, container: "webm", codec: "vp9", width: 320, height: 240, fps: 24, role: "original")]
        if !unsupported, let mp4 = Bundle.main.url(forResource: "sample.mp4", withExtension: nil, subdirectory: "media") {
            result.append(NativeMediaVariant(url: mp4, container: "mp4", codec: "h264", width: 320, height: 240, fps: 24, role: "sample"))
        }
        return result
    }

    var body: some View {
        VStack(spacing: 16) {
            switch model.state {
            case .idle, .loading: ProgressView("media.loading")
            case .ready:
                VideoPlayer(player: model.player)
                Text("media.quality.mp4").font(.caption).foregroundStyle(.secondary)
            case .unsupported:
                ContentUnavailableView("media.unsupported.title", systemImage: "play.slash", description: Text("media.unsupported.description"))
            case .failed:
                ContentUnavailableView("media.failed.title", systemImage: "exclamationmark.triangle", description: Text("media.failed.description"))
            }
            if let originalURL {
                Button("media.download.original") { exportOriginal(originalURL) }
                ShareLink("media.open.external", item: originalURL)
            }
        }
        .padding()
        .navigationTitle("probe.video.title")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load(variants: variants) }
        .onDisappear { model.stop() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { model.player.pause() } }
        .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .data, defaultFilename: "sample.webm") { result in
            if case .failure = result { exportFailed = true }
            exportDocument = nil
        }
        .alert("media.export.failed", isPresented: $exportFailed) { Button("action.ok", role: .cancel) {} }
    }

    private func exportOriginal(_ url: URL) {
        Task {
            do {
                let data = try await Task.detached { try Data(contentsOf: url) }.value
                exportDocument = OriginalMediaDocument(data: data)
                exporting = true
            } catch { exportFailed = true }
        }
    }
}
