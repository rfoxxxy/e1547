package e1547.api

import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.*
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.runTest
import kotlin.test.*

class UserStatsContractTest {
    private suspend fun user(body: String, context: kotlin.coroutines.CoroutineContext): ApiUser {
        val client = ApiClient(HttpClient(MockEngine { respond(body) }), "https://api.test", "fixture", context)
        try {
            val result = CompletableDeferred<UserResponse>()
            client.fetchUser("reader") { result.complete(it) }
            return assertNotNull(result.await().user)
        } finally { client.close() }
    }

    @Test fun profileStatsFollowTheReferenceFieldsAndDefaults() = runTest {
        val full = user("""{"id":1,"name":"reader","created_at":"2020-01-01","level_string":"Member","pool_version_count":3,"artist_version_count":0,"wiki_page_version_count":5,"note_update_count":7,"upload_karma":-2,"upload_slots":10,"positive_feedback_count":1,"neutral_feedback_count":2,"negative_feedback_count":0,"can_approve_posts":true,"can_upload_free":true,"is_banned":true,"is_verified":false}""", coroutineContext)
        assertEquals(3, full.poolUpdateCount); assertEquals(0, full.artistUpdateCount); assertEquals(5, full.wikiUpdateCount)
        assertEquals(7, full.noteUpdateCount); assertEquals(-2, full.uploadKarma); assertEquals(10, full.uploadSlots)
        assertEquals(1, full.positiveFeedbackCount); assertEquals(2, full.neutralFeedbackCount); assertEquals(0, full.negativeFeedbackCount)
        assertTrue(full.canApprovePosts); assertTrue(full.canUploadFree); assertTrue(full.banned); assertFalse(full.verified)
        val minimal = user("""{"id":2,"name":"guest"}""", coroutineContext)
        assertNull(minimal.poolUpdateCount); assertNull(minimal.uploadKarma); assertNull(minimal.positiveFeedbackCount)
        assertFalse(minimal.canApprovePosts); assertFalse(minimal.canUploadFree); assertFalse(minimal.banned)
        assertTrue(minimal.verified, "Missing verification means verified, as in the reference")
    }
}
