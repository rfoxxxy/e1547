import SwiftUI

/// Feedback belongs to the list, so dismissing a context menu cannot discard a
/// download's progress or a failed mutation. No modal presentation races a menu.
private struct PostOperationFeedback: ViewModifier {
    let session: AccountSession
    @Bindable var exporter: OriginalExportCoordinator
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.safeAreaBar(edge: .bottom, spacing: 0) {
                if exporter.downloading || failure != nil || batch != nil {
                    feedback.padding(12).glassEffect(.regular, in: .rect(cornerRadius: 20)).padding(.horizontal, 16).padding(.vertical, 8)
                }
            }.scrollEdgeEffectStyle(.soft, for: .bottom)
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                if exporter.downloading || failure != nil || batch != nil {
                    feedback.padding(12).frame(maxWidth: .infinity).background(.bar)
                }
            }
        }
    }
    private var failure: PostOperationFailure? { session.api?.postMutations.latestFailure }
    private var batch: NativeTaskBatchProgress? { session.identityStore.tasks.batch }
    private var feedback: some View {
        VStack(spacing: 10) {
            if let batch {
                HStack(spacing: 12) {
                    ProgressView(value: batch.fraction).frame(maxWidth: .infinity)
                    NavigationLink(value: AppRoute.tasks) {
                        Text("tasks.progress \(batch.processed) \(batch.total)").font(.subheadline.monospacedDigit())
                    }
                }
            }
            if exporter.downloading {
                HStack {
                    ProgressView("media.download.progress")
                    Spacer(minLength: 8)
                    Button("action.cancel") { exporter.cancelPending() }
                }
            }
            if let failure {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("post.operation.failed \(failure.postID)").font(.subheadline.weight(.semibold))
                        Text(failure.error.message).font(.footnote)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button("action.dismiss", systemImage: "xmark") { session.api?.postMutations.clearError(id: failure.postID) }
                        .labelStyle(.iconOnly).padding(4)
                }
            }
        }
    }
}
extension View {
    func postOperationFeedback(session: AccountSession, exporter: OriginalExportCoordinator) -> some View {
        modifier(PostOperationFeedback(session: session, exporter: exporter))
    }
}
