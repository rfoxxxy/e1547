import Foundation
import SwiftUI

/// Native product destinations remain unset until the owner configures them.
/// Reference-project destinations below are attribution, never update targets.
struct NativeProductConfiguration {
    var releases: URL?
    var support: URL?
    var community: URL?
    var donations: URL?
    var donorFeed: URL?
    static let current = Self()
}
struct DeveloperUnlock {
    private var taps = 0
    private var last: Date?
    mutating func tap(at now: Date = .now) -> Bool {
        if last.map({ now.timeIntervalSince($0) > 2 }) ?? true { taps = 0 }
        last = now; taps += 1
        if taps == 7 { taps = 0; return true }
        return false
    }
}
struct OriginalProjectDonor: Decodable, Identifiable {
    let name: String
    var id: String { name }
    static var bundled: [Self] {
        guard let url = Bundle.main.url(forResource: "OriginalProjectDonors", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }
}
struct AboutView: View {
    @NativePreferenceStorage("developer.enabled") private var developer = false
    @State private var unlock = DeveloperUnlock()
    private let product = NativeProductConfiguration.current
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0" }
    private var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1" }
    var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    Button {
                        if unlock.tap() { developer = true }
                    } label: { Image("BrandIcon").resizable().frame(width: 72, height: 72).clipShape(.rect(cornerRadius: 16)) }
                    .buttonStyle(.plain).accessibilityLabel("about.appIcon")
                    VStack(alignment: .leading, spacing: 4) {
                        Text("app.name").font(.title2.weight(.semibold))
                        Text("about.version \(version) \(build)").foregroundStyle(.secondary)
                    }
                }
                NavigationLink("about.releaseNotes") { CurrentReleaseNotes(version: version) }
                if let releases = product.releases { Link("about.releases", destination: releases) }
            }
            if product.support != nil || product.community != nil {
                Section("about.contact") {
                    if let support = product.support { Link("about.support", destination: support) }
                    if let community = product.community { Link("about.community", destination: community) }
                }
            }
            Section {
                Text("about.nativeAttribution")
                Link("about.originalSource", destination: URL(string: "https://github.com/clynamic/e1547")!)
                NavigationLink("about.originalSupporters") { OriginalSupportersView() }
                NavigationLink("about.licenses") { NativeLicensesView() }
            } header: { Text("about.attribution") }
            if developer { Section { Label("about.developerEnabled", systemImage: "hammer") } }
        }
        .navigationTitle("route.about")
    }
}
private struct CurrentReleaseNotes: View {
    let version: String
    var body: some View {
        List {
            Section {
                Text("about.releaseNotes.native")
                Text("about.releaseNotes.features")
            } header: { Text(version) }
        }.navigationTitle("about.releaseNotes")
    }
}
private struct OriginalSupportersView: View {
    private let donors = OriginalProjectDonor.bundled
    var body: some View {
        List {
            Section { Text("about.originalSupporters.help") }
            ForEach(donors) { Text($0.name) }
            if donors.isEmpty { Text("about.resourceUnavailable") }
        }.navigationTitle("about.originalSupporters")
    }
}
private struct NativeLicensesView: View {
    var body: some View {
        List {
            NavigationLink { BundledLicenseView(name: "e1547", resource: "e1547-LICENSE") } label: { Text(verbatim: "e1547 · GPL-3.0") }
            NavigationLink { BundledLicenseView(name: "Kingfisher", resource: "Kingfisher-LICENSE") } label: { Text(verbatim: "Kingfisher · MIT") }
            NavigationLink { BundledLicenseView(name: "Kotlin / Ktor / kotlinx", resource: "Kotlin-LICENSE") } label: { Text(verbatim: "Kotlin / Ktor / kotlinx · Apache-2.0") }
        }.navigationTitle("about.licenses")
    }
}
private struct BundledLicenseView: View {
    let name: String
    let resource: String
    @State private var text: String?
    var body: some View {
        ScrollView {
            if let text { Text(verbatim: text).font(.callout.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
            else { Text("about.resourceUnavailable").padding() }
        }
        .navigationTitle(name)
        .task {
            if let url = Bundle.main.url(forResource: resource, withExtension: "txt") { text = try? String(contentsOf: url, encoding: .utf8) }
        }
    }
}
