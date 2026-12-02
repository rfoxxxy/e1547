import SwiftUI
import UIKit

struct HistoryDescriptionRequest: Identifiable {
    let id = UUID()
    let recordID: UUID
    let owner: Identity
}
struct HistoryDescriptionView: View {
    let request: HistoryDescriptionRequest
    let session: AccountSession
    let openEntry: () -> Void
    @State private var entry: HistoryDescription?
    @State private var loading = true
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NativeRouteStack(session: session) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let entry {
                        Button(action: openEntry) {
                            Text(entry.title ?? entry.link).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                        if let text = entry.text, !text.isEmpty {
                            NativeDTextContent(text: text, session: session).textSelection(.enabled)
                        } else { Text("history.noDescription").foregroundStyle(.secondary) }
                    } else if loading { ProgressView("history.loadingPreview") }
                    else if failed {
                        Text("history.failed").foregroundStyle(.secondary)
                        Button("action.retry", action: load)
                    } else { Text("history.entryMissing").foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle("history.description").navigationBarTitleDisplayMode(.inline)
            .flowFooter { FlowActionButton(title: "action.done") { dismiss() } }
            .task { load() }
        }
        // A short description begins in the native half-height sheet; long
        // content remains scrollable and can expand using the system detent.
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .allowsHitTesting(session.identity == request.owner)
        .onChange(of: session.identity) { if session.identity != request.owner { entry = nil; dismiss() } }
    }
    private func load() {
        guard session.identity == request.owner else { dismiss(); return }
        loading = true; failed = false
        defer { loading = false }
        do { entry = try session.identityStore.activity.history.description(id: request.recordID, identityID: request.owner.id) }
        catch { failed = true }
    }
}

struct HistoryShareRequest: Identifiable {
    let id = UUID()
    let url: URL
}
struct HistoryShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct HistoryRowDescription: View {
    let text: String
    var body: some View {
        Text(verbatim: text).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
    }
}
