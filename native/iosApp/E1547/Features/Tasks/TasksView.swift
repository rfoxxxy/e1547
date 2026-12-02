import SwiftUI

struct TasksView: View {
    let session: AccountSession
    @State private var rows: [NativeQueuedTask] = []
    @State private var rowsRevision = UUID()
    @State private var query = ""
    @State private var failed = false
    @State private var exporter = OriginalExportCoordinator()
    @Environment(\.nativeContentNavigation) private var navigation
    private var queue: NativeTaskQueue { session.identityStore.tasks }
    private var visible: [NativeQueuedTask] {
        guard !query.isEmpty else { return rows }
        return rows.filter { task in
            let action = String(localized: String.LocalizationValue("tasks.action." + task.action.rawValue))
            let status = String(localized: String.LocalizationValue("tasks.status." + task.status.rawValue))
            let title = task.action == .download ? task.filename : String(localized: "post.title \(task.postID)")
            let failure = task.error.map { String(localized: String.LocalizationValue("tasks.error." + $0.rawValue)) } ?? ""
            let date = task.createdAt.formatted(.dateTime.day().month().year().hour().minute())
            return [action, status, title, failure, date, String(task.postID)].contains { $0.localizedStandardContains(query) }
        }
    }
    private var listSurface: some View {
        List {
            if let batch = queue.batch {
                Section {
                    ProgressView(value: batch.fraction)
                    Text("tasks.progress \(batch.processed) \(batch.total)").foregroundStyle(.secondary)
                }
            }
            if let error = queue.error { Text(error.message).foregroundStyle(.secondary) }
            if failed { Text("tasks.error.storage").foregroundStyle(.secondary) }
            ForEach(visible) { task in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        if task.owner == session.identity { LocalRecordThumbnail(postID: task.postID, session: session).frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 6)) }
                        Image(systemName: task.action == .download ? "square.and.arrow.down" : task.action == .favorite ? "heart" : "heart.slash")
                        Text(task.action.title).font(.headline)
                        Spacer()
                        Text(task.status.title).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(task.action == .download ? task.filename : String(localized: "post.title \(task.postID)")).lineLimit(2)
                    Text(task.createdAt, format: .dateTime.day().month().year().hour().minute()).font(.caption).foregroundStyle(.secondary)
                    if task.status == .running, let value = queue.fractions[task.id] { ProgressView(value: value) }
                    if task.status == .saving { ProgressView("tasks.savingHelp") }
                    if let error = task.error {
                        Text(error.message).font(.subheadline).foregroundStyle(.secondary)
                        if error == .challenge, session.identity == task.owner { SessionChallengeButton(session: session) }
                    }
                    HStack {
                        Button("post.open") { navigation.open(.post(task.postID)) }
                        Spacer()
                        if task.status.cancellable { Button("action.cancel") { queue.cancel(task) } }
                        if task.status == .failed || task.status == .cancelled || task.status == .paused { Button("action.retry") { Task { await queue.retry(task) } } }
                    }.buttonStyle(.borderless)
                    if let file = queue.localOriginal(task), task.status != .saving {
                        HStack {
                            Button("tasks.exportFile", systemImage: "square.and.arrow.down") { exporter.exported = ExportedOriginal(url: file) }
                            Spacer()
                            ShareLink(item: file) { Label("action.share", systemImage: "square.and.arrow.up") }
                        }.buttonStyle(.borderless)
                    }
                }.padding(.vertical, 4)
                .contextMenu {
                    Button("post.open", systemImage: "arrow.up.forward.app") { navigation.open(.post(task.postID)) }
                    if task.status.terminal || task.status == .paused { Button("tasks.dismiss", role: .destructive) { queue.dismiss(task) } }
                }
                .swipeActions { if task.status.terminal || task.status == .paused { Button("tasks.dismiss", role: .destructive) { queue.dismiss(task) } } }
            }
            if visible.isEmpty, !failed {
                if query.isEmpty { ContentUnavailableView("tasks.empty", systemImage: "checkmark.circle") }
                else { ContentUnavailableView.search(text: query) }
            }
        }
    }
    var body: some View {
        listSurface
        .navigationTitle("route.tasks")
        .nativeContextSearch(text: $query, session: session, prompt: "tasks.search", live: true)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("tasks.cancelAll") { if let id = session.identity?.id { queue.cancelAll(identityID: id) } }.disabled(!rows.contains { $0.status.cancellable })
                    Button("tasks.clearDone") { if let id = session.identity?.id { queue.clearDone(identityID: id) } }.disabled(!rows.contains { $0.status == .completed || $0.status == .cancelled })
                } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("tasks.options") }
            }
        }
        .originalExportPresentation(exporter, identityGeneration: session.generation)
        .task { reload() }
        .onChange(of: queue.revision) { reload() }
        .onChange(of: session.identity) { reload() }
    }
    private func reload() {
        defer { rowsRevision = UUID() }
        guard let identity = session.identity else { rows = []; return }
        do { rows = try queue.repository.all(identityID: identity.id); failed = false }
        catch { failed = true }
    }
}
