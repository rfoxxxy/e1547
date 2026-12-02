import SwiftUI

struct HistoryView: View {
    let session: AccountSession
    @State private var rows: [HistoryItem] = []
    @State private var filter = HistoryFilter()
    @State private var page = 1
    @State private var hasMore = true
    @State private var loadedOwner: Identity?
    @State private var loadedFilter = HistoryFilter()
    @State private var initialized = false
    @State private var selection: Set<UUID> = []
    @State private var editMode = EditMode.inactive
    @State private var error = false
    @State private var filters = false
    @State private var clearing = false
    @State private var descriptionRequest: HistoryDescriptionRequest?
    @State private var sharing: HistoryShareRequest?
    @Environment(\.nativeContentNavigation) private var navigation
    @Environment(\.openURL) private var openURL
    private var activity: NativeActivity { session.identityStore.activity }
    private var loadedIDs: Set<UUID> { Set(rows.map(\.id)) }
    private var allLoadedSelected: Bool { !loadedIDs.isEmpty && loadedIDs.isSubset(of: selection) }
    private var listSurface: some View {
        List(selection: $selection) {
            ForEach(rows) { item in
                Group {
                    if editMode == .active { row(item) }
                    else { Button { open(item) } label: { row(item) }.buttonStyle(.plain) }
                }.tag(item.id)
                    .contextMenu {
                        Button("action.open", systemImage: "arrow.up.right") { open(item) }
                        if item.hasDescription || !item.previewLoaded {
                            Button("history.description", systemImage: "text.alignleft") {
                                if let owner = session.identity, owner.id == item.identityID { descriptionRequest = HistoryDescriptionRequest(recordID: item.id, owner: owner) }
                            }
                        }
                        Button("action.share", systemImage: "square.and.arrow.up") {
                            if let url = absoluteURL(item) { sharing = HistoryShareRequest(url: url) }
                        }
                        Button("action.delete", role: .destructive) { remove([item.id]) }
                    }
                    .swipeActions { Button("action.delete", role: .destructive) { remove([item.id]) } }
                    .task(id: item.id) { if !item.previewLoaded { loadPreview(item) } }
            }
            if error { Text("history.failed"); Button("action.retry") { load() } }
            else if hasMore { ProgressView().onAppear { load() } }
            else if rows.isEmpty { ContentUnavailableView("history.empty", systemImage: "clock") }
        }
    }
    private func row(_ item: HistoryItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if item.previewLoaded { Text(item.request.title ?? item.request.link).font(.headline).foregroundStyle(.primary).lineLimit(2) }
            else { Text("history.loadingPreview").foregroundStyle(.secondary) }
            Text(item.request.visitedAt, format: .dateTime.day().month().year().hour().minute()).font(.caption).foregroundStyle(.secondary)
            if let subtitle = item.request.subtitle, !subtitle.isEmpty {
                HistoryRowDescription(text: subtitle)
            }
            if !item.request.thumbnailPostIDs.isEmpty {
                HStack(spacing: 4) { ForEach(Array(item.request.thumbnailPostIDs.enumerated()), id: \.offset) { _, id in LocalRecordThumbnail(postID: id, session: session).frame(width: 64, height: 64).clipShape(.rect(cornerRadius: 6)) } }
            }
        }
    }
    var body: some View {
        listSurface
        .navigationTitle("route.history")
        .nativeContextSearch(text: $filter.title, session: session, prompt: "history.search", onSubmit: reset)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("search.filters", systemImage: "line.3.horizontal.decrease") { filters = true } }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(LocalizedStringKey(allLoadedSelected ? "posts.selection.none" : "posts.selection.all")) {
                        editMode = .active
                        selection = allLoadedSelected ? [] : loadedIDs
                    }.disabled(rows.isEmpty)
                    EditButton()
                    Button("history.clear", role: .destructive) { clearing = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("history.options")
                .accessibilityIdentifier("history.options")
            }
        }
        .localSelectionBar(visible: !selection.isEmpty) {
            Button("history.deleteSelected", role: .destructive) { remove(selection.intersection(loadedIDs)) }.buttonStyle(.borderedProminent).controlSize(.large)
        }
        .environment(\.editMode, $editMode)
        .onChange(of: editMode) { if editMode != .active { selection = [] } }
        .confirmationDialog("history.clearConfirm", isPresented: $clearing, titleVisibility: .visible) { Button("history.clear", role: .destructive) { remove(nil) }; Button("action.cancel", role: .cancel) {} }
        .sheet(isPresented: $filters) { HistoryFilterView(filter: $filter) }
        .sheet(item: $descriptionRequest) { request in
            HistoryDescriptionView(request: request, session: session) {
                descriptionRequest = nil
                if session.identity == request.owner { open(id: request.recordID, owner: request.owner) }
            }
        }
        .sheet(item: $sharing) { HistoryShareSheet(url: $0.url) }
        .task { if !initialized || loadedOwner != session.identity { reset() } }
        .onChange(of: filter) { if filter != loadedFilter { reset() } }
        .onChange(of: session.identity) { selection = []; descriptionRequest = nil; sharing = nil; reset() }
        .onChange(of: activity.revision) { reset() }
    }
    private func absoluteURL(_ item: HistoryItem) -> URL? {
        guard let owner = session.identity, owner.id == item.identityID else { return nil }
        return absoluteURL(id: item.id, owner: owner)
    }
    private func absoluteURL(id: UUID, owner: Identity) -> URL? {
        guard session.identity == owner else { return nil }
        do {
            guard let link = try activity.history.link(id: id, identityID: owner.id) else { error = true; return nil }
            return URL(string: owner.host + link)
        } catch { self.error = true; return nil }
    }
    private func loadPreview(_ item: HistoryItem) {
        guard session.identity?.id == item.identityID, !Task.isCancelled else { return }
        do {
            guard let preview = try activity.history.preview(id: item.id, identityID: item.identityID),
                  let index = rows.firstIndex(where: { $0.id == item.id && $0.identityID == item.identityID }) else { return }
            rows[index] = preview.applying(to: rows[index])
        } catch { self.error = true }
    }
    private func open(_ item: HistoryItem) {
        guard let owner = session.identity, owner.id == item.identityID else { return }
        open(id: item.id, owner: owner)
    }
    private func open(id: UUID, owner: Identity) {
        guard let url = absoluteURL(id: id, owner: owner) else { return }
        if let route = ContentLink(url.absoluteString)?.route { navigation.open(route) } else { openURL(url) }
    }
    private func load() {
        guard hasMore, let identity = session.identity else { return }
        do {
            let next = try activity.history.page(identityID: identity.id, page: page, filter: filter)
            rows += next; page += 1; hasMore = next.count == 75; error = false
        } catch { self.error = true }
    }
    private func reset() {
        initialized = true; loadedOwner = session.identity; loadedFilter = filter
        selection = []
        rows = []; page = 1; hasMore = true; error = false; load()
    }
    private func remove(_ ids: Set<UUID>?) {
        guard let identity = session.identity else { return }
        do { try activity.history.remove(ids: ids, identityID: identity.id); reset() }
        catch { self.error = true }
    }
}

private struct HistoryFilterView: View {
    @Binding var filter: HistoryFilter
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                TextField("history.title", text: $filter.title)
                TextField("history.description", text: $filter.subtitle)
                TextField("history.link", text: $filter.link).textInputAutocapitalization(.never).autocorrectionDisabled()
                Toggle("history.filterDate", isOn: Binding(get: { filter.day != nil }, set: { filter.day = $0 ? .now : nil }))
                if filter.day != nil { DatePicker("history.date", selection: Binding(get: { filter.day ?? .now }, set: { filter.day = $0 }), displayedComponents: .date) }
                Section("history.category") {
                    ForEach(HistoryRequest.Category.allCases, id: \.rawValue) { value in
                        Toggle(LocalizedStringKey("history.category." + value.rawValue), isOn: Binding(get: { filter.categories.contains(value) }, set: { if $0 { filter.categories.insert(value) } else { filter.categories.remove(value) } }))
                    }
                }
                Section("history.type") {
                    ForEach(HistoryRequest.Kind.allCases, id: \.rawValue) { value in
                        Toggle(LocalizedStringKey("history.type." + value.rawValue), isOn: Binding(get: { filter.types.contains(value) }, set: { if $0 { filter.types.insert(value) } else { filter.types.remove(value) } }))
                    }
                }
                Button("history.resetFilters") { filter = HistoryFilter() }
            }
            .navigationTitle("search.filters")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("action.done") { dismiss() } } }
        }
    }
}

struct HistorySettings: View {
    let session: AccountSession
    @State private var preferences = HistoryPreferences()
    @State private var error = false
    var body: some View {
        Section {
            Toggle("history.recording", isOn: $preferences.recording)
            Toggle("history.retention", isOn: $preferences.trim)
            if error { Text("history.failed").foregroundStyle(.secondary) }
        } header: { Text("route.history") } footer: { Text("history.retentionHelp") }
        .task(id: session.identity?.id) {
            if let id = session.identity?.id { preferences = (try? session.identityStore.activity.history.preferences(for: id)) ?? HistoryPreferences() }
        }
        .onChange(of: preferences) {
            guard let id = session.identity?.id else { return }
            do { try session.identityStore.activity.history.setPreferences(preferences, for: id); error = false }
            catch { self.error = true }
        }
    }
}
