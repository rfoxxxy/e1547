package cc.neonteam.e1547.core.api

import e1547.api.*

suspend fun ApiClient.awaitUser(lookup: String): UserResponse = awaitApi { fetchUser(lookup, it) }
suspend fun ApiClient.awaitWiki(lookup: String): WikiResponse = awaitApi { fetchWiki(lookup, it) }
suspend fun ApiClient.awaitWikis(page: Int, query: Map<String, String>): WikiListResponse = awaitApi { fetchWikis(page, 40, query, it) }
suspend fun ApiClient.awaitComment(id: Long): CommentResponse = awaitApi { fetchComment(id, it) }
suspend fun ApiClient.awaitComments(page: Int, query: Map<String, String>): CommentsResponse = awaitApi { fetchComments(page, 40, query, it) }
suspend fun ApiClient.awaitTopic(id: Long): TopicResponse = awaitApi { fetchTopic(id, it) }
suspend fun ApiClient.awaitTopics(page: Int, query: Map<String, String>): TopicsResponse = awaitApi { fetchTopics(page, 40, query, it) }
suspend fun ApiClient.awaitReply(id: Long): ReplyResponse = awaitApi { fetchReply(id, it) }
suspend fun ApiClient.awaitReplies(page: Int, query: Map<String, String>): RepliesResponse = awaitApi { fetchReplies(page, 40, query, it) }
suspend fun ApiClient.awaitCommentVote(id: Long, score: Int): VoteResponse = awaitApi { voteComment(id, score, false, it) }
suspend fun ApiClient.awaitCommentWrite(postId: Long, id: Long?, body: String): StatusResponse = awaitApi {
    if (id == null) createComment(postId, body, it) else updateComment(id, body, it)
}
suspend fun ApiClient.awaitReplyWrite(topicId: Long, id: Long?, body: String): StatusResponse = awaitApi {
    if (id == null) createReply(topicId, body, it) else updateReply(id, body, it)
}
suspend fun ApiClient.awaitTicket(type: String, id: Long, reason: String, reportReason: Int?): StatusResponse = awaitApi { createTicket(type, id, reason, reportReason, it) }
suspend fun ApiClient.awaitFlag(id: Long, reason: String, parent: Long?): StatusResponse = awaitApi { createFlag(id, reason, parent, it) }
suspend fun ApiClient.awaitFlags(id: Long, page: Int): FlagsResponse = awaitApi { fetchFlags(page, 40, mapOf("search[post_id]" to id.toString()), it) }
suspend fun ApiClient.awaitBlacklist(username: String, text: String): StatusResponse = awaitApi { updateBlacklist(username, text, it) }
