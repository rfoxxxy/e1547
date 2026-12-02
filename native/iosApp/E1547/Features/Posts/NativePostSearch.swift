import SwiftUI
import UIKit
import Observation

/// SwiftUI owns the search controller and its navigation transition. UIKit only
/// decorates the public search field; it never installs or removes navigation items.
struct NativePostSearch: ViewModifier {
    @Binding var text: String
    let session: AccountSession
    let model: PostsModel?
    @Binding var tileWidth: Double
    let theme: AppTheme
    var viewport: NativePostSearchViewport? = nil
    var isActive = true
    var persistentBar = false
    let onSubmit: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft = PostSearchDraft(expression: "")
    @State private var fieldAccess = PostSearchFieldAccess()
    @State private var presented = false
    @FocusState private var fieldFocused: Bool
    private var placement: SearchFieldPlacement {
        if #available(iOS 26.0, *) { persistentBar ? .navigationBarDrawer(displayMode: .always) : .automatic }
        else { .navigationBarDrawer(displayMode: .always) }
    }
    func body(content: Content) -> some View {
        let suggestions = draft.suggestions
        return Group {
            if isActive { topSearch(content, suggestions: suggestions) }
            else { content }
        }
        .onChange(of: isActive) {
            if !isActive { presented = false; draft.cancel(); draft.expanded = false }
        }
        .onChange(of: model.map(ObjectIdentifier.init)) {
            presented = false; draft.cancel(); draft.expanded = false
        }
    }
    private func topSearch(_ content: Content, suggestions: [TagSuggestion]) -> some View {
        let showsEditor = presented && draft.expanded
        let surface = content
            .allowsHitTesting(!showsEditor)
            .accessibilityElement(children: showsEditor ? .ignore : .contain)
            .accessibilityHidden(showsEditor)
            .overlay {
                if showsEditor {
                    PostSearchResults(draft: draft, model: model, session: session,
                        tileWidth: $tileWidth, theme: theme, select: complete, submit: submit)
                        .background(Color(uiColor: .systemBackground))
                }
            }
        return nativeSearchControl(surface, suggestions: suggestions)
            .onAppear {
                draft.expression = text
                draft.cursor = fieldAccess.cursor ?? text.utf16.count
                let binding = $text
                let draft = draft
                let access = fieldAccess
                draft.changed = { [weak draft, weak access] value in
                    binding.wrappedValue = value
                    access?.setText(value, cursor: draft?.cursor ?? value.utf16.count)
                }
            }
            .onDisappear { draft.cancel() }
            .onChange(of: text) {
                draft.expression = text
                draft.cursor = fieldAccess.cursor ?? text.utf16.count
                if presented { draft.autocomplete(api: session.api) }
            }
            .onChange(of: fieldFocused) {
                if fieldFocused { draft.autocomplete(api: session.api) }
                else { draft.cancel() }
            }
            .onChange(of: presented) {
                if presented { draft.autocomplete(api: session.api) }
                else {
                    draft.cancel(); draft.expanded = false
                    if let query = model?.query { text = query; draft.expression = query }
                }
            }
            .onChange(of: session.generation) {
                draft.cancel(); presented = false; draft.expanded = false
            }
    }
    private func nativeSearchControl<Surface: View>(_ surface: Surface, suggestions: [TagSuggestion]) -> some View {
        surface
            .searchable(text: $text, isPresented: $presented,
                placement: placement, prompt: Text("search.prompt"))
            .searchFocused($fieldFocused)
            .tint(theme.tint)
            .searchSuggestions {
                if presented, !draft.expanded {
                    ForEach(suggestions) { suggestion in
                        Button { complete(suggestion) } label: { SearchSuggestionRow(suggestion: suggestion) }
                            .accessibilityIdentifier("search.suggestion." + suggestion.name)
                    }
                    .submitScope()
                }
            }
            .onSubmit(of: .search, submit)
            .background {
                PostSearchFieldDecoration(access: fieldAccess, text: text, expanded: draft.expanded,
                    expandedNow: { draft.expanded },
                    tint: UIColor(theme.tint), toggle: toggleFilters,
                    edited: {
                        draft.cursor = fieldAccess.cursor ?? text.utf16.count
                        if presented { draft.autocomplete(api: session.api) }
                    })
                    .frame(width: 0, height: 0)
            }
    }
    private func toggleFilters() {
        draft.cursor = fieldAccess.cursor ?? draft.cursor
        presented = true
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) {
            draft.expanded.toggle()
        }
        fieldAccess.setEditing(!draft.expanded, cursor: draft.cursor)
        draft.autocomplete(api: session.api)
    }
    private func complete(_ suggestion: TagSuggestion) {
        let cursor = fieldAccess.cursor ?? draft.cursor
        let result = SearchExpression(raw: draft.expression).completing(suggestion.name, cursorUTF16: cursor,
                                                                       terminated: suggestion.complete)
        draft.cursor = result.cursorUTF16
        draft.edit(result.text)
        draft.cancel()
        fieldAccess.setEditing(true, cursor: result.cursorUTF16)
    }
    private func submit() {
        let submitted = text
        draft.cancel()
        draft.expanded = false
        viewport?.reset()
        onSubmit(submitted)
        // End keyboard editing, not search presentation. Deactivating search
        // clears UIKit's field and causes a visible clear/refill on iOS 18.
        fieldFocused = false
    }
}

@MainActor @Observable final class PostSearchDraft {
    var expression: String
    var expanded = false
    var suggestions: [TagSuggestion] = []
    var cursor = 0
    var storageError = false
    var changed: ((String) -> Void)?
    private var suggestionTask: Task<Void, Never>?
    init(expression: String) { self.expression = expression; cursor = expression.utf16.count }
    func edit(_ value: String) {
        expression = value
        cursor = min(cursor, value.utf16.count)
        changed?(value)
    }
    func autocomplete(api: NativeAPI?) {
        suggestionTask?.cancel()
        let token = SearchExpression(raw: expression).activeToken(cursorUTF16: cursor).search
        guard !expanded, !token.isEmpty, let api else { suggestions = []; return }
        suggestionTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(200))
                // Metatags complete from their own tables, pools and users; other terms search tags.
                let found = try await MetatagSuggestions.suggest(token, service: api)
                try Task.checkCancellation()
                #if DEBUG
                print("[PostSearchDraft] suggestions: term=\(token) count=\(found.count) open=\(found.filter { !$0.complete }.count)")
                #endif
                self?.suggestions = found
            } catch { if !Task.isCancelled { self?.suggestions = [] } }
        }
    }
    func cancel() { suggestionTask?.cancel(); suggestions = [] }
}

@MainActor final class PostSearchFieldAccess {
    private(set) weak var field: UISearchTextField?
    private weak var owner: AnyObject?
    func attach(_ field: UISearchTextField, owner: AnyObject) {
        self.field = field; self.owner = owner
    }
    func detach(owner: AnyObject) {
        // SwiftUI can attach the replacement decoration before dismantling its
        // predecessor. Only the current owner may clear the shared field.
        guard self.owner === owner else { return }
        field = nil; self.owner = nil
    }
    var cursor: Int? {
        guard let field, let range = field.selectedTextRange else { return nil }
        return field.offset(from: field.beginningOfDocument, to: range.end)
    }
    func setText(_ text: String, cursor: Int) {
        guard let field else { return }
        if field.text != text { field.text = text }
        setCursor(cursor)
    }
    func setCursor(_ cursor: Int) {
        guard let field, let position = field.position(from: field.beginningOfDocument,
            offset: min(cursor, (field.text ?? "").utf16.count)) else { return }
        field.selectedTextRange = field.textRange(from: position, to: position)
    }
    func setEditing(_ editing: Bool, cursor: Int) {
        if editing { field?.becomeFirstResponder(); setCursor(cursor) }
        else { field?.resignFirstResponder() }
    }
}

struct PostSearchFieldDecoration: UIViewControllerRepresentable {
    let access: PostSearchFieldAccess
    let text: String
    let expanded: Bool
    let expandedNow: () -> Bool
    let tint: UIColor
    let toggle: () -> Void
    let edited: () -> Void
    func makeUIViewController(context: Context) -> SearchFieldDecorationController {
        SearchFieldDecorationController(configuration: self)
    }
    func updateUIViewController(_ controller: SearchFieldDecorationController, context: Context) {
        controller.update(self)
    }
    static func dismantleUIViewController(_ controller: SearchFieldDecorationController, coordinator: ()) {
        controller.detach()
    }
}

@MainActor final class SearchFieldDecorationController: UIViewController {
    private var configuration: PostSearchFieldDecoration
    private weak var field: UISearchTextField?
    private let disclosure = UIButton(type: .system)
    private var appearing = false

    init(configuration: PostSearchFieldDecoration) {
        self.configuration = configuration
        super.init(nibName: nil, bundle: nil)
        disclosure.frame = CGRect(x: 0, y: 0, width: 38, height: 36)
        disclosure.setImage(UIImage(systemName: "chevron.down"), for: .normal)
        disclosure.accessibilityIdentifier = "search.filters.disclosure"
        disclosure.addTarget(self, action: #selector(toggleFilters), for: .touchUpInside)
    }
    required init?(coder: NSCoder) { nil }
    override func loadView() { view = UIView(); view.isUserInteractionEnabled = false }
    override func didMove(toParent parent: UIViewController?) { super.didMove(toParent: parent); decorate() }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated); appearing = true; decorate()
        if #available(iOS 26.0, *), transitionCoordinator != nil {
            // UIKit hides the live stacked search bar after preparing a pop,
            // leaving a text-only transition snapshot until completion. Restore
            // its native glass after that preparation, before the next frame.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.appearing, let bar = self.liveSearchBar,
                      bar.window != nil, bar.alpha == 0 else { return }
                UIView.performWithoutAnimation { bar.alpha = 1 }
            }
        }
    }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); appearing = false }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); decorate() }

    private var liveSearchBar: UISearchBar? {
        var candidate: UIView? = configuration.access.field
        while let view = candidate {
            if let bar = view as? UISearchBar {
                return bar
            }
            candidate = view.superview
        }
        return nil
    }

    func update(_ configuration: PostSearchFieldDecoration) {
        let changed = self.configuration.expanded != configuration.expanded
        self.configuration = configuration
        let transform = configuration.expanded ? CGAffineTransform(rotationAngle: .pi) : .identity
        if changed && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.disclosure.imageView?.transform = transform
            }
        } else { disclosure.imageView?.transform = transform }
        disclosure.tintColor = configuration.tint
        disclosure.accessibilityLabel = String(localized: configuration.expanded ? "search.collapseFilters" : "search.expandFilters")
        disclosure.accessibilityValue = String(localized: configuration.expanded ? "search.filters.expanded" : "search.filters.collapsed")
        decorate()
    }
    private func decorate() {
        var candidate = parent
        while let controller = candidate {
            if let search = controller.navigationItem.searchController {
                let current = search.searchBar.searchTextField
                if field !== current {
                    detach()
                    field = current
                    current.addTarget(self, action: #selector(edited), for: .editingChanged)
                    current.addTarget(self, action: #selector(beganEditing), for: .editingDidBegin)
                }
                configuration.access.attach(current, owner: self)
                search.obscuresBackgroundDuringPresentation = false
                if current.leftView !== disclosure {
                    current.leftView = disclosure
                    current.leftViewMode = .always
                }
                // UIKit clears the displayed search field on deactivation even
                // when SwiftUI retains its binding. Keep the inactive field in
                // sync with that binding as the native controller lays out.
                if !search.isActive, current.text != configuration.text {
                    search.searchBar.text = configuration.text
                }
                return
            }
            candidate = controller.parent
        }
    }
    func detach() {
        field?.removeTarget(self, action: #selector(edited), for: .editingChanged)
        field?.removeTarget(self, action: #selector(beganEditing), for: .editingDidBegin)
        configuration.access.detach(owner: self)
        field = nil
        // Do not remove the search controller or change bar geometry while its
        // owning SwiftUI page is being pushed offscreen or revealed by a pop.
    }
    @objc private func toggleFilters() { configuration.toggle() }
    @objc private func edited() { configuration.edited() }
    @objc private func beganEditing() {
        // Collapsing filters requests focus synchronously, before SwiftUI has
        // delivered the next representable update. Read the live draft so the
        // previous expanded snapshot cannot immediately dismiss that focus.
        if configuration.expandedNow() { field?.resignFirstResponder() }
        else { configuration.edited() }
    }
}

struct PostSearchResults: View {
    @Bindable var draft: PostSearchDraft
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: PostsModel?
    let session: AccountSession
    @Binding var tileWidth: Double
    let theme: AppTheme
    let select: (TagSuggestion) -> Void
    let submit: () -> Void
    private var expression: Binding<String> { Binding(get: { draft.expression }, set: { draft.edit($0) }) }
    var body: some View {
        Group {
            if draft.expanded {
                Form {
                    SearchFilterControls(expression: expression)
                    Section {
                        Button("search.saveHome") {
                            do { try session.saveHomeQuery(draft.expression) }
                            catch { draft.storageError = true }
                        }
                    }
                    Section("posts.density") { Slider(value: $tileWidth, in: 80...240, step: 20) }
                    if let model, !model.countedTags.isEmpty {
                        Section("search.loadedTags") {
                            ForEach(model.countedTags, id: \.name) { item in
                                Button { draft.edit(SearchExpression(raw: draft.expression).appending(item.name).raw) } label: {
                                    HStack { Text(item.name); Spacer(); Text(item.count.formatted()).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                List(draft.suggestions) { suggestion in
                    Button { select(suggestion) } label: { SearchSuggestionRow(suggestion: suggestion) }
                }.listStyle(.plain)
            }
        }
        .flowFooter {
            if draft.expanded {
                FlowActionButton(title: "route.search", action: submit).transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: draft.expanded)
        .alert("error.storage", isPresented: $draft.storageError) { Button("action.ok", role: .cancel) {} }
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.tint)
    }
}

struct SearchSuggestionRow: View {
    let suggestion: TagSuggestion
    var body: some View {
        HStack {
            TagCategoryStripe(category: TagCategory(id: suggestion.category))
            Text(suggestion.name)
            Spacer()
            if let count = suggestion.count {
                Text(count.formatted(.number.notation(.compactName))).foregroundStyle(.secondary)
            }
        }
    }
}
