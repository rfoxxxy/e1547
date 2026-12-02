import SwiftUI
import Observation

/// Keeps draft editing separate from the last submitted query. Live local
/// filtering is rolled back on Cancel; server searches run only on submission.
@MainActor @Observable final class NativeListSearchContext {
    private(set) var expression = ""
    private let text: Binding<String>
    private let live: Bool
    private let valid: () -> Bool
    private let onSubmit: () -> Void
    private var original = ""
    private var editing = false

    init(text: Binding<String>, live: Bool, valid: @escaping () -> Bool, onSubmit: @escaping () -> Void) {
        self.text = text; self.live = live; self.valid = valid; self.onSubmit = onSubmit
    }
    var isValid: Bool { valid() }
    func begin() { original = text.wrappedValue; expression = original; editing = true }
    func updateQuery(_ value: String) {
        guard editing, isValid else { return }
        expression = value
        if live { text.wrappedValue = value }
    }
    func commit() {
        guard editing, isValid else { return }
        original = expression; text.wrappedValue = expression; onSubmit()
    }
    func finish() {
        guard editing else { return }
        editing = false
        if live, text.wrappedValue == expression { text.wrappedValue = original }
        expression = original
    }
}

private struct NativeContextSearch: ViewModifier {
    @Binding var text: String
    let session: AccountSession
    let prompt: LocalizedStringResource
    let live: Bool
    let onSubmit: () -> Void
    @State private var legacyDrawerInitialized = false
    @State private var presented = false
    @State private var context: NativeListSearchContext?
    @FocusState private var fieldFocused: Bool
    private var placement: SearchFieldPlacement {
        // On iOS 27, automatic placement can hide the Files filename control
        // after a quick return from a searchable collection.
        if #available(iOS 26.0, *) { .navigationBarDrawer(displayMode: .automatic) }
        else { .toolbar }
    }
    private var expression: Binding<String> {
        Binding(get: { presented ? context?.expression ?? text : text }, set: { value in
            guard presented else { return }
            context?.updateQuery(value)
        })
    }
    func body(content: Content) -> some View {
        content
            .searchable(text: expression, isPresented: $presented, placement: placement, prompt: Text(prompt))
            .searchFocused($fieldFocused)
            .onSubmit(of: .search) { context?.commit(); fieldFocused = false }
            .background {
                if #unavailable(iOS 26.0) {
                    LegacySearchDrawer(initialized: $legacyDrawerInitialized).frame(width: 1, height: 1)
                }
            }
            .onAppear { configure() }
            .onDisappear { context?.finish(); presented = false }
            .onChange(of: presented) {
                if presented { context?.begin() }
                else { context?.finish() }
            }
            .onChange(of: session.generation) {
                context?.finish(); presented = false; context = nil; configure()
            }
            .onChange(of: session.state) { configure() }
    }
    private func configure() {
        guard context?.isValid != true, let identity = session.identity else { return }
        let generation = session.generation, session = session
        context = NativeListSearchContext(text: $text, live: live, valid: { [weak session] in
            session?.identity == identity && session?.generation == generation
        }, onSubmit: onSubmit)
    }
}

extension View {
    func nativeContextSearch(text: Binding<String>, session: AccountSession,
        prompt: LocalizedStringResource, live: Bool = false, onSubmit: @escaping () -> Void = {}) -> some View {
        modifier(NativeContextSearch(text: text, session: session, prompt: prompt, live: live, onSubmit: onSubmit))
    }
}
