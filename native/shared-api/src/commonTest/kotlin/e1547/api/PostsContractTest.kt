package e1547.api

import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.*
import io.ktor.http.*
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.*
import kotlin.test.*

class PostsContractTest {
    private val raw = """[{"id":1,"flags":{"deleted":false},"files":{"meta":{"ext":"jpg","size":4096,"has_sample":true},"original":{"url":"https://media.test/one.jpg","width":100,"height":200},"preview":{"jpg":"https://media.test/preview.jpg","webp":"https://media.test/preview.webp"},"sample":{"jpg":"https://media.test/sample.jpg","webp":"https://media.test/sample.webp"}},"tags":{"artist":["artist_name"],"general":["tag"]},"uploader_id":42,"uploader_name":"reader","rating":"q","stats":{"score":{"up":13,"down":-1,"total":12},"fav_count":3,"is_favorited":true,"vote":1,"comment_count":2},"description":"line1\nline2","sources":["https://source.test/path"],"pools":[9],"relationships":{"parent_id":4,"children":[7,8]},"has":{"parent":true,"children":true,"active_children":true,"sample":true},"created_at":"2026-01-01T00:00:00Z"},{"id":2,"rating":"s","tags":{},"stats":{"score":{"total":0},"fav_count":0},"uploader_id":42,"pools":[],"files":{"meta":{"ext":"jpg","size":1000,"has_sample":false},"original":{"url":null,"width":100,"height":100},"preview":{"jpg":null},"sample":{"jpg":null}},"flags":{"deleted":false}},{"id":3,"rating":"s","tags":{},"stats":{"score":{"total":0},"fav_count":0},"uploader_id":42,"pools":[],"files":{"meta":{"ext":"jpg","size":1000,"has_sample":false},"original":{"url":null,"width":100,"height":100}},"flags":{"deleted":true}}]"""

    @Test fun malformedBlacklistMetadataNeverFallsBackToSafeValues() = runTest {
        val valid = Json.parseToJsonElement(raw).jsonArray.first().jsonObject
        val invalid = buildList {
            listOf("rating", "tags", "uploader_id", "stats", "pools", "flags", "files").forEach { add(JsonObject(valid - it)) }
            add(JsonObject(valid + ("rating" to JsonPrimitive("unknown"))))
            add(JsonObject(valid + ("tags" to buildJsonObject { put("general", JsonPrimitive("gore")) })))
            add(JsonObject(valid + ("tags" to buildJsonObject { put("general", JsonArray(listOf(JsonPrimitive(7)))) })))
            val stats = valid.getValue("stats").jsonObject
            listOf("score", "fav_count").forEach { add(JsonObject(valid + ("stats" to JsonObject(stats - it)))) }
            val files = valid.getValue("files").jsonObject
            val meta = files.getValue("meta").jsonObject
            val original = files.getValue("original").jsonObject
            listOf("ext", "size").forEach { add(JsonObject(valid + ("files" to JsonObject(files + ("meta" to JsonObject(meta - it)))))) }
            listOf("width", "height").forEach { add(JsonObject(valid + ("files" to JsonObject(files + ("original" to JsonObject(original - it)))))) }
            add(JsonObject(valid + ("pools" to JsonArray(listOf(JsonPrimitive("not-an-id"))))))
            add(JsonObject(valid + ("flags" to JsonObject(emptyMap()))))
        }
        for (post in invalid) {
            val client = ApiClient(HttpClient(MockEngine { respond(post.toString()) }),
                "https://api.test", "fixture", coroutineContext)
            try {
                val result = CompletableDeferred<PostResponse>()
                client.fetchPost(1) { result.complete(it) }
                val response = result.await()
                assertEquals(ApiErrorKind.INVALID_RESPONSE, response.error?.kind)
                assertNull(response.post)
            } finally { client.close() }
        }
    }

    @Test fun postsRetainRawCountAndMetadataBeforeNativeVisibilityFiltering() = runTest {
        val client = ApiClient(HttpClient(MockEngine { request ->
            assertEquals("score:>=20 order:rank ( fox ~wolf )", request.url.parameters["tags"])
            assertEquals("2", request.url.parameters["page"])
            assertEquals("75", request.url.parameters["limit"])
            assertEquals("reader", request.url.parameters["search[name]"])
            assertEquals("true", request.url.parameters["v2"])
            assertEquals("extended", request.url.parameters["mode"])
            respond(raw)
        }), "https://api.test", "fixture", coroutineContext)
        try {
            val result = CompletableDeferred<PostsResponse>()
            client.fetchPosts(2, 75, mapOf("tags" to "score:>=20 order:rank ( fox ~wolf )", "search[name]" to "reader")) { result.complete(it) }
            val response = result.await()
            assertNull(response.error)
            assertEquals(3, response.rawCount)
            assertEquals(listOf(1L, 2L, 3L), response.posts.map { it.id })
            val post = response.posts[0]
            assertEquals(listOf("artist_name"), post.tags["artist"])
            assertEquals(4096L, post.fileSize)
            assertEquals(100, post.width)
            assertEquals("line1\nline2", post.description)
            assertEquals(4L, post.parentId)
            assertEquals(listOf(7L, 8L), post.children)
            assertEquals(listOf(9L), post.poolIds)
            assertTrue(post.favorited)
            assertEquals(1, post.vote)
            assertEquals(12, post.score)
            assertEquals(3, post.favoriteCount)
            assertEquals(2, post.commentCount)
            assertTrue(post.hasChildren)
            assertEquals(200, post.height)
            assertEquals("jpg", post.fileExtension)
            assertEquals("https://media.test/one.jpg", post.fileUrl)
            assertEquals("https://media.test/preview.jpg", post.previewUrl)
            assertEquals("https://media.test/sample.jpg", post.sampleUrl)
            assertEquals(listOf("original" to "https://media.test/one.jpg", "sample" to "https://media.test/sample.jpg"),
                post.mediaVariants.map { it.role to it.url })
            assertEquals("jpg", post.mediaVariants.first().container)
            assertFalse(response.posts[1].deleted)
            assertNull(response.posts[1].previewUrl)
            assertNull(response.posts[1].sampleUrl)
            assertFalse(response.posts[1].hasChildren)
            assertFalse(response.posts[1].favoriteStateKnown)
            assertNull(response.posts[1].fileUrl)
            assertTrue(response.posts[2].deleted)
        } finally { client.close() }
    }

    @Test fun favoritesDropTagsAndPreserveOtherFilters() = runTest {
        val client = ApiClient(HttpClient(MockEngine { request ->
            assertEquals("/favorites.json", request.url.encodedPath)
            assertNull(request.url.parameters["tags"])
            assertEquals("42", request.url.parameters["user_id"])
            assertEquals("true", request.url.parameters["v2"])
            assertEquals("extended", request.url.parameters["mode"])
            respond("[]")
        }), "https://api.test", "fixture", coroutineContext)
        try {
            val result = CompletableDeferred<PostsResponse>()
            client.fetchFavorites(1, 75, mapOf("tags" to "must be dropped", "user_id" to "42")) { result.complete(it) }
            assertEquals(0, result.await().rawCount)
        } finally { client.close() }
    }

    @Test fun expectedRailsEmptyObjectIsEmptyButUnknownWrapperIsInvalid() = runTest {
        for ((body, valid) in listOf("{}" to true, "[]" to true, "{\"posts\":[]}" to true, "{\"unrelated\":[]}" to false)) {
            val client = ApiClient(HttpClient(MockEngine { respond(body) }), "https://api.test", "fixture", coroutineContext)
            try {
                val result = CompletableDeferred<PostsResponse>()
                client.fetchPosts(1, 75, emptyMap()) { result.complete(it) }
                val response = result.await()
                if (valid) { assertNull(response.error); assertEquals(0, response.rawCount) }
                else assertEquals(ApiErrorKind.INVALID_RESPONSE, response.error?.kind)
            } finally { client.close() }
        }
    }

    @Test fun tagAutocompleteAndPoolOrderRemainWireData() = runTest {
        val client = ApiClient(HttpClient(MockEngine { request ->
            when (request.url.encodedPath) {
                "/tags/autocomplete.json" -> {
                    assertEquals("fox*", request.url.parameters["search[name_matches]"])
                    respond("""[{"id":1,"name":"fox","category":0,"post_count":50}]""")
                }
                "/pools/7.json" -> respond("""{"id":7,"name":"comic","post_ids":[3,1,999],"post_count":3,"is_active":false,"description":"body"}""")
                else -> error("Unexpected endpoint")
            }
        }), "https://api.test", "fixture", coroutineContext)
        try {
            val tags = CompletableDeferred<TagsResponse>()
            client.autocompleteTags("fox*") { tags.complete(it) }
            assertEquals("fox", tags.await().tags.single().name)
            val pool = CompletableDeferred<PoolResponse>()
            client.fetchPool(7) { pool.complete(it) }
            val value = assertNotNull(pool.await().pool)
            assertEquals(listOf(3L, 1L, 999L), value.postIds)
            assertFalse(value.active)
        } finally { client.close() }
    }
}
