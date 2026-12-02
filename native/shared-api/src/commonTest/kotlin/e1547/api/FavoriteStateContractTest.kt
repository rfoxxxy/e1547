package e1547.api

import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.runTest
import kotlin.test.*

class FavoriteStateContractTest {
    @Test fun onlyBooleanWireTokensProveFavoriteState() = runTest {
        val values = listOf(null, "null", "\"true\"", "\"false\"", "0", "1", "{}", "[]", "true", "false")
        for (value in values) {
            val favorite = value?.let { ",\"is_favorited\":$it" }.orEmpty()
            val body = """{"id":1,"files":{"meta":{"ext":"jpg","size":1,"has_sample":false},"original":{"url":null,"width":1,"height":1}},"rating":"s","tags":{},"stats":{"score":{"total":0},"fav_count":0$favorite},"uploader_id":1,"flags":{"deleted":false},"pools":[]}"""
            val client = ApiClient(HttpClient(MockEngine { respond(body) }), "https://fixture.invalid", "test", coroutineContext)
            try {
                val pending = CompletableDeferred<PostResponse>()
                client.fetchPost(1) { pending.complete(it) }
                val response = pending.await()
                assertNull(response.error)
                val post = assertNotNull(response.post)
                assertEquals(value == "true" || value == "false", post.favoriteStateKnown, "wire token: $value")
                if (post.favoriteStateKnown) assertEquals(value == "true", post.favorited)
            } finally { client.close() }
        }
        // Existing platform/domain fixtures intentionally describe a known state without wire decoding.
        assertTrue(ApiPost(1, null, null, emptyList()).favoriteStateKnown)
    }
}
