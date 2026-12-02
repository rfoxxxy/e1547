import Foundation

@MainActor protocol CommunityWriting {
    func comment(id: Int64) async throws -> NativeComment
    func reply(id: Int64) async throws -> NativeReply
    func createComment(postID: Int64, body: String) async throws
    func updateComment(id: Int64, body: String) async throws
    func createReply(topicID: Int64, body: String) async throws
    func updateReply(id: Int64, body: String) async throws
}
extension NativeAPI: CommunityWriting {}

@MainActor enum CommunitySubmission {
    static func comment(body: String, editingID: Int64?, postID: Int64, currentUserID: Int64,
                        api: any CommunityWriting, model: CommunityListModel<NativeComment>) async throws {
        if let editingID {
            let loaded = model.items.first { $0.id == editingID }
            let target: NativeComment
            if let loaded { target = loaded } else { target = try await api.comment(id: editingID) }
            guard target.creatorID == currentUserID, target.postID == postID else { throw NativeAPIError.authentication }
            var optimistic = target; optimistic.body = body; optimistic.updatedAt = ISO8601DateFormatter().string(from: .now)
            if loaded != nil {
                try await model.mutate(id: editingID, optimistic: optimistic) { try await api.updateComment(id: editingID, body: body); return optimistic }
            } else {
                // Recovery can reload page one while this draft belongs to a
                // later page. A missing loaded row must never become a create.
                try await api.updateComment(id: editingID, body: body)
                await model.refresh()
            }
        } else {
            try await api.createComment(postID: postID, body: body)
            await model.refresh()
        }
    }
    static func reply(body: String, editingID: Int64?, topicID: Int64, currentUserID: Int64, locked: Bool,
                      api: any CommunityWriting, model: CommunityListModel<NativeReply>) async throws {
        // The current e621 server rejects body updates as well as new replies in
        // locked topics for normal members. Do not repeat the old menu's mistake.
        guard !locked else { throw NativeAPIError.validation }
        if let editingID {
            let loaded = model.items.first { $0.id == editingID }
            let target: NativeReply
            if let loaded { target = loaded } else { target = try await api.reply(id: editingID) }
            guard target.creatorID == currentUserID, target.topicID == topicID else { throw NativeAPIError.authentication }
            var optimistic = target; optimistic.body = body; optimistic.updatedAt = ISO8601DateFormatter().string(from: .now)
            if loaded != nil {
                try await model.mutate(id: editingID, optimistic: optimistic) { try await api.updateReply(id: editingID, body: body); return optimistic }
            } else {
                try await api.updateReply(id: editingID, body: body)
                await model.refresh()
            }
        } else {
            try await api.createReply(topicID: topicID, body: body)
            await model.refresh()
        }
    }
}
