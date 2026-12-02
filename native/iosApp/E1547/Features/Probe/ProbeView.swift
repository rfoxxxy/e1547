import SwiftUI

struct ProbeView: View {
    @State private var apiResult: LocalizedStringKey = "probe.api.idle"
    @State private var running = false
    @State private var request: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("probe.introduction")
                }
                Section("probe.api.title") {
                    Text(apiResult).foregroundStyle(.secondary)
                    Button("probe.api.run") { runAPI() }.disabled(running)
                    if running { Button("action.cancel", role: .cancel) { request?.cancel() } }
                }
                Section("probe.images.title") {
                    ForEach(ProbeMedia.allCases) { sample in
                        if let url = sample.url {
                            NavigationLink {
                                ZoomImageView(url: url)
                                    .navigationTitle(imageTitle(sample))
                                    .navigationBarTitleDisplayMode(.inline)
                            } label: { Text(imageTitle(sample)) }
                        }
                    }
                }
                Section("probe.video.title") {
                    NavigationLink("probe.video.mp4") { VideoProbeView(unsupported: false) }
                    NavigationLink("probe.video.unsupported") { VideoProbeView(unsupported: true) }
                }
            }
            .navigationTitle("app.name")
            .onDisappear { request?.cancel() }
        }
    }

    private func imageTitle(_ sample: ProbeMedia) -> LocalizedStringKey {
        switch sample {
        case .jpeg: "probe.image.jpeg"
        case .png: "probe.image.png"
        case .gif: "probe.image.gif"
        case .webp: "probe.image.webp"
        case .large: "probe.image.large"
        }
    }

    private func runAPI() {
        request?.cancel()
        running = true
        apiResult = "probe.api.loading"
        request = Task { @MainActor in
            let api = NativeAPI(baseURL: "http://127.0.0.1:18087")
            defer { api.close(); running = false }
            do {
                let post = try await api.post(id: 1)
                apiResult = post.mediaVariants.isEmpty ? "probe.api.empty" : "probe.api.success"
            } catch is CancellationError {
                apiResult = "probe.api.cancelled"
            } catch {
                apiResult = "probe.api.failed"
            }
        }
    }
}
