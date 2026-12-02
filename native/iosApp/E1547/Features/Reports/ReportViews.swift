import SwiftUI

struct ReportForm: View {
    let target: ReportTarget
    let session: AccountSession
    @State private var reason = ""
    @State private var category: PostReportCategory?
    @State private var saving = false
    @State private var error: NativeAPIError?
    @Environment(\.dismiss) private var dismiss
    private var allowed: Bool { session.state == .ready && session.identity?.username != nil }
    private var valid: Bool { !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (target.kind != .post || category != nil) }
    var body: some View {
        Form {
            Section("report.target") { ReportTargetPreview(target: target, session: session) }
            if target.kind == .post {
                Section {
                    Picker("report.category", selection: $category) {
                        Text("report.chooseCategory").tag(nil as PostReportCategory?)
                        ForEach(PostReportCategory.allCases.reversed()) { Text($0.title).tag(Optional($0)) }
                    }
                    if let category { Text(category.explanation).foregroundStyle(.secondary) }
                }
            }
            Section("report.reason") {
                TextField("report.reason.placeholder", text: $reason, axis: .vertical).lineLimit(4...12)
            }
            if let error { Text(error.message).foregroundStyle(.red) }
            if error == .challenge { SessionChallengeButton(session: session) }
            if !allowed { Text("report.loginRequired").foregroundStyle(.secondary) }
            if saving { ProgressView("community.sending") }
        }
        .disabled(saving)
        .navigationTitle("route.report").navigationBarTitleDisplayMode(.inline)
        .flowFooter { FlowActionButton(title: "report.submit", action: send).disabled(!allowed || !valid || saving) }
        .onChange(of: session.identity) { dismiss() }
        .onChange(of: session.generation) { saving = false; error = nil }
    }
    private func send() {
        guard allowed, valid, !saving, let api = session.api else { return }
        let generation = session.generation, reason = reason, category = category
        saving = true; error = nil
        Task {
            do {
                try await api.createTicket(type: target.ticketType, id: target.id, reason: reason, category: category?.rawValue)
                guard generation == session.generation else { return }
                dismiss()
            } catch { if generation == session.generation { self.error = error as? NativeAPIError ?? .transport } }
            if generation == session.generation { saving = false }
        }
    }
}

struct FlagForm: View {
    let postID: Int64
    let session: AccountSession
    @State private var reason: DeletionFlagReason?
    @State private var parent = ""
    @State private var saving = false
    @State private var error: NativeAPIError?
    @Environment(\.dismiss) private var dismiss
    private var allowed: Bool { session.state == .ready && session.identity?.username != nil }
    private var parentID: Int64? { Int64(parent.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private var valid: Bool {
        guard let reason else { return false }
        return !reason.requiresParent || (parentID.map { $0 > 0 && $0 != postID } == true)
    }
    var body: some View {
        Form {
            Section("report.target") { ReportTargetPreview(target: ReportTarget(kind: .post, id: postID), session: session) }
            Section {
                Picker("flag.reason", selection: $reason) {
                    Text("flag.chooseReason").tag(nil as DeletionFlagReason?)
                    ForEach(DeletionFlagReason.allCases) { Text($0.title).tag(Optional($0)) }
                }
                if let reason {
                    Text(reason.explanation).foregroundStyle(.secondary)
                    if reason.requiresParent {
                        TextField("flag.superiorPost", text: $parent).keyboardType(.numberPad)
                        if !parent.isEmpty, !valid { Text("flag.parentInvalid").foregroundStyle(.red) }
                    }
                }
                NavigationLink(value: AppRoute.wiki("e621:flag_for_deletion")) { Label("flag.help", systemImage: "questionmark.circle") }
            }
            if !allowed { Text("report.loginRequired").foregroundStyle(.secondary) }
            if let error { Text(error.message).foregroundStyle(.red) }
            if error == .challenge { SessionChallengeButton(session: session) }
            if saving { ProgressView("community.sending") }
        }
        .disabled(saving)
        .navigationTitle("route.flag").navigationBarTitleDisplayMode(.inline)
        .flowFooter { FlowActionButton(title: "flag.submit", action: send).disabled(!allowed || !valid || saving) }
        .onChange(of: session.identity) { dismiss() }
        .onChange(of: session.generation) { saving = false; error = nil }
    }
    private func send() {
        guard allowed, valid, !saving, let reason, let api = session.api else { return }
        let generation = session.generation, parentID = reason.requiresParent ? parentID : nil
        saving = true; error = nil
        Task {
            do {
                try await api.createFlag(postID: postID, reason: reason.rawValue, parentID: parentID)
                guard generation == session.generation else { return }
                dismiss()
            } catch { if generation == session.generation { self.error = error as? NativeAPIError ?? .transport } }
            if generation == session.generation { saving = false }
        }
    }
}

struct ReportTargetPreview: View {
    let target: ReportTarget
    let session: AccountSession
    @State private var post: Post?
    @State private var comment: NativeComment?
    @State private var reply: NativeReply?
    @State private var user: NativeUser?
    @State private var error: NativeAPIError?
    @State private var owner: UUID?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("report.targetID \(target.id)").font(.headline)
            if owner == session.generation, session.state == .ready {
                if let post, let cache = session.mediaCache {
                    let blocked = !BlacklistMatcher.deniers(for: post, rules: session.preferences.blacklist.components(separatedBy: .newlines)).isEmpty
                    PostContextPreview(post: post, cache: cache, blocked: blocked, fileState: .of(post, session: session))
                } else if let comment {
                    Text(comment.creatorName).font(.subheadline)
                    if session.isBlocked("user:\(comment.creatorID)") { Text("community.blockedAuthor").foregroundStyle(.secondary) }
                    else { NativeDTextContent(text: comment.body, session: session) }
                } else if let reply {
                    Text(reply.creatorName).font(.subheadline)
                    if session.isBlocked("user:\(reply.creatorID)") { Text("community.blockedAuthor").foregroundStyle(.secondary) }
                    else { NativeDTextContent(text: reply.body, session: session) }
                } else if let user {
                    HStack { ProfileAvatar(user: user, session: session).frame(width: 44, height: 44); Text(user.name) }
                }
            } else if let error { Text(error.message).foregroundStyle(.secondary) }
            else { ProgressView("community.loading") }
        }
        .task(id: "\(target.kind.rawValue)-\(target.id)-\(session.generation)-\(session.state == .ready)") {
            post = nil; comment = nil; reply = nil; user = nil; owner = nil; error = nil
            guard session.state == .ready, let api = session.api else { return }
            let generation = session.generation
            do {
                switch target.kind {
                case .post:
                    let value = try await api.post(id: target.id)
                    guard !Task.isCancelled, generation == session.generation else { return }; post = value
                case .comment:
                    let value = try await api.comment(id: target.id)
                    guard !Task.isCancelled, generation == session.generation else { return }; comment = value
                case .reply:
                    let value = try await api.reply(id: target.id)
                    guard !Task.isCancelled, generation == session.generation else { return }; reply = value
                case .user:
                    let value = try await api.user(lookup: String(target.id))
                    guard !Task.isCancelled, generation == session.generation else { return }; user = value
                }
                owner = generation
            } catch { if !Task.isCancelled, generation == session.generation { self.error = error as? NativeAPIError ?? .transport } }
        }
    }
}
