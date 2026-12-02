package e1547.api

import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.*
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.runTest
import kotlin.test.*

class UserSearchContractTest {
    @Test fun userListUsesGenericQueryAndDecodesPartialUsers() = runTest {
        val client = ApiClient(HttpClient(MockEngine { request ->
            assertEquals("/users.json", request.url.encodedPath)
            assertEquals("fox*", request.url.parameters["search[name_matches]"])
            assertEquals("post_upload_count", request.url.parameters["search[order]"])
            assertEquals("10", request.url.parameters["limit"])
            respond("""[{"id":7,"name":"fox_artist","level_string":"Member","post_upload_count":12,"created_at":"2020-01-01"},{"id":8,"name":"foxtrot"}]""")
        }), "https://api.test", "fixture", coroutineContext)
        try {
            val result = CompletableDeferred<UsersResponse>()
            client.fetchUsers(1, 10, mapOf("search[name_matches]" to "fox*", "search[order]" to "post_upload_count")) { result.complete(it) }
            val response = result.await()
            assertNull(response.error)
            assertEquals(listOf("fox_artist", "foxtrot"), response.users.map { it.name })
            assertEquals(12, response.users[0].postUploadCount)
        } finally { client.close() }
    }
}
