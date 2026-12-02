import SwiftUI

struct OnboardingView: View {
    private enum Stage: Hashable {
        case welcome, appearance, account
        var title: LocalizedStringKey {
            switch self {
            case .welcome: "onboarding.title.welcome"
            case .appearance: "appearance.title"
            case .account: "onboarding.title.account"
            }
        }
    }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var footerGlass
    let store: IdentityStore
    let session: AccountSession
    let onComplete: () -> Void
    @NativePreferenceStorage("appearance.theme") private var theme = AppTheme.system.rawValue
    @State private var path: [Stage] = []
    @State private var login = false
    @State private var completionRequested = false
    private var currentStage: Stage { path.last ?? .welcome }

    var body: some View {
        NavigationStack(path: $path) {
            page(.welcome)
                .navigationDestination(for: Stage.self) { page($0) }
        }
        .flowFooter {
            footer.animation(reduceMotion ? nil : .smooth(duration: 0.35), value: currentStage)
        }
        .sheet(isPresented: $login) {
            IdentityEditor(store: store) { identity in
                if store.activate(identity.id) {
                    session.activate(identity)
                    complete()
                }
            }
        }
    }

    private func page(_ stage: Stage) -> some View {
        stageContent(stage)
            .navigationTitle(stage.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { OnboardingToolbar(onSkip: complete) }
    }

    @ViewBuilder private func stageContent(_ stage: Stage) -> some View {
        switch stage {
        case .welcome:
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.containerRelativeFrame(.vertical) { length, _ in length * 0.12 }.accessibilityHidden(true)
                    VStack(spacing: 20) {
                    Image("BrandIcon").resizable().scaledToFit().frame(width: 80, height: 80)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).accessibilityHidden(true)
                    Text("onboarding.welcome").font(.largeTitle.bold()).multilineTextAlignment(.center)
                    Text("onboarding.description").font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                    .padding(32)
                    .frame(maxWidth: .infinity)
                }
            }
        case .appearance:
            Form {
                Section {
                    Picker("appearance.theme", selection: $theme) {
                        ForEach(AppTheme.allCases) { Text($0.title).tag($0.rawValue) }
                    }.pickerStyle(.inline)
                } header: { Text("onboarding.theme") } footer: { Text("onboarding.theme.help") }
            }
        case .account:
            Form {
                Section {
                    Label("identity.guest", systemImage: "person.crop.circle")
                    Text("onboarding.guest.help").foregroundStyle(.secondary)
                    Button("onboarding.login") { login = true }
                } header: { Text("onboarding.account") }
                if let active = store.active, active.username != nil {
                    Section { Text(active.displayName); Text(active.host).foregroundStyle(.secondary) }
                }
            }
        }
    }

    @ViewBuilder private var footer: some View {
        if #available(iOS 26.0, *) { GlassEffectContainer(spacing: 12) { footerLayout } }
        else { footerLayout }
    }
    @ViewBuilder private var footerLayout: some View {
        if dynamicTypeSize.isAccessibilitySize { VStack(spacing: 12) { stepActions(currentStage) } }
        else { HStack(spacing: 12) { stepActions(currentStage) } }
    }

    @ViewBuilder private func stepActions(_ stage: Stage) -> some View {
        if stage != .welcome {
            FlowActionButton(title: "action.back", primary: false, glassIdentity: "back", namespace: footerGlass, reduceMotion: reduceMotion) {
                guard currentStage == stage, !path.isEmpty else { return }
                path.removeLast()
            }.frame(maxWidth: stage == .account && !dynamicTypeSize.isAccessibilitySize ? 120 : .infinity)
                .accessibilityIdentifier("onboarding.back")
        }
        FlowActionButton(title: LocalizedStringKey(stage == .account ? "onboarding.start" : "action.next"), glassIdentity: "next", namespace: footerGlass, reduceMotion: reduceMotion, accent: (AppTheme(rawValue: theme) ?? .system).tint) {
            guard currentStage == stage else { return }
            switch stage {
            case .welcome: path.append(.appearance)
            case .appearance: path.append(.account)
            case .account: complete()
            }
        }.accessibilityIdentifier("onboarding.next")
    }

    private func complete() {
        guard !completionRequested else { return }
        completionRequested = true
        onComplete()
    }
}

private struct OnboardingToolbar: ToolbarContent {
    let onSkip: () -> Void
    var body: some ToolbarContent {
        ToolbarItem(id: "onboarding.skip", placement: .topBarTrailing) {
            Button("action.skip", action: onSkip).id("onboarding.skip")
        }
    }
}
