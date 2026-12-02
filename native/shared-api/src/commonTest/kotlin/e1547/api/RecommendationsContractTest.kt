package e1547.api

import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.*
import io.ktor.http.*
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.runTest
import kotlin.test.*

class RecommendationsContractTest {
    // Shape recorded from e621 `/posts/{id}/similar/artist.json` on 2026-12-01.
    private val body = """{"post_id":10,"model_version":"x","results":[{"post_id":12,"score":1,"explanation":null},{"post_id":99,"score":1,"explanation":null},{"post_id":11,"score":1,"explanation":null}],"post_data":[
        {"id":11,"created_at":"2023-05-04T14:06:36.461-04:00","file_ext":"jpg","width":2604,"height":3638,"size":556385,"preview_url":"https://media.test/p11.jpg","sample_url":"https://media.test/s11.jpg","file_url":"https://media.test/f11.jpg","uploader_id":7,"uploader":"someone","score":118,"fav_count":263,"is_favorited":true,"vote":0,"comment_count":0,"flags":"","pools":"4 5","rating":"e","tags":"canine fox male"},
        {"id":12,"created_at":"2023-05-04T14:06:36.461-04:00","file_ext":"webm","width":100,"height":50,"size":1,"preview_url":null,"sample_url":null,"file_url":null,"uploader_id":7,"uploader":null,"score":-2,"fav_count":0,"vote":null,"comment_count":3,"flags":"deleted","pools":"","rating":"s","tags":"wolf"}
    ]}"""

    @Test fun artistRecommendationsKeepResultOrderAndSkipMissingPostData() = runTest {
        val client = ApiClient(HttpClient(MockEngine { request ->
            assertEquals("/posts/10/similar/artist.json", request.url.encodedPath)
            assertEquals("6", request.url.parameters["limit"])
            respond(body)
        }), "https://api.test", "fixture", coroutineContext)
        try {
            val result = CompletableDeferred<PostSummariesResponse>()
            client.fetchArtistRecommendations(10, 6) { result.complete(it) }
            val response = result.await()
            assertNull(response.error)
            assertEquals(listOf(12L, 11L), response.posts.map { it.id })
            val fox = response.posts[1]
            assertEquals(listOf("canine", "fox", "male"), fox.tags)
            assertEquals(listOf(4L, 5L), fox.poolIds)
            assertEquals("e", fox.rating)
            assertEquals("https://media.test/p11.jpg", fox.previewUrl)
            assertEquals("https://media.test/s11.jpg", fox.sampleUrl)
            assertEquals(2604, fox.width); assertEquals("jpg", fox.fileExtension)
            assertEquals(118, fox.score); assertEquals(263, fox.favoriteCount); assertTrue(fox.favorited)
            assertEquals(7L, fox.uploaderId); assertFalse(fox.deleted)
            val wolf = response.posts[0]
            assertTrue(wolf.deleted); assertNull(wolf.previewUrl); assertEquals(emptyList(), wolf.poolIds)
        } finally { client.close() }
    }

    @Test fun malformedRecommendationBlacklistMetadataIsInvalid() = runTest {
        for (broken in listOf(body.replace("\"rating\":\"e\"", "\"rating\":\"x\""), body.replace("\"tags\":\"wolf\"", "\"tags\":7"),
            body.replace(",\"post_data\":[", ",\"other\":["))) {
            val client = ApiClient(HttpClient(MockEngine { respond(broken) }), "https://api.test", "fixture", coroutineContext)
            try {
                val result = CompletableDeferred<PostSummariesResponse>()
                client.fetchArtistRecommendations(10, null) { result.complete(it) }
                assertEquals(ApiErrorKind.INVALID_RESPONSE, result.await().error?.kind)
            } finally { client.close() }
        }
    }
}
