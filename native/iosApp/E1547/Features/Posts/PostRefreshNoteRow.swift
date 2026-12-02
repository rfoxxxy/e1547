import SwiftUI

/// A pulled post list's note, shown where the refresh indicator was.
struct PostRefreshNoteRow: View {
    let note: PostRefreshNote
    var body: some View {
        Text(note.text)
            .font(.footnote).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity).padding(.vertical, 6)
            .transition(.opacity)
            .accessibilityIdentifier("posts.refreshNote")
    }
}

extension View {
    /// Clears a shown refresh note after the reference's duration.
    func postRefreshNoteLifetime(_ note: Binding<PostRefreshNote?>, reduceMotion: Bool) -> some View {
        task(id: note.wrappedValue) {
            guard let shown = note.wrappedValue else { return }
            AccessibilityNotification.Announcement(String(localized: shown.text)).post()
            try? await Task.sleep(for: PostRefreshNote.visible)
            guard !Task.isCancelled, note.wrappedValue == shown else { return }
            #if DEBUG
            print("[PostRefreshNote] hidden: note=\(shown)")
            #endif
            withAnimation(reduceMotion ? nil : .default) { note.wrappedValue = nil }
        }
    }
}
