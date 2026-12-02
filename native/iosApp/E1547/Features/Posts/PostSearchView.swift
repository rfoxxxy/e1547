import SwiftUI

struct TemporaryBlacklistView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: PostsModel
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("blacklist.enabled", isOn: $model.blacklistEnabled)
                    Toggle("blacklist.showPlaceholders", isOn: $model.showBlocked)
                } footer: { Text("blacklist.temporary.help") }
                Section("blacklist.matchingRules") {
                    ForEach(model.blockedRules, id: \.self) { rule in
                        Toggle(rule, isOn: Binding(get: { !model.allowedRules.contains(rule) }, set: {
                            if $0 { model.allowedRules.remove(rule) } else { model.allowedRules.insert(rule) }
                        }))
                    }
                }
            }
            .navigationTitle("blacklist.temporary")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("action.done") { dismiss() } } }
        }
    }
}
