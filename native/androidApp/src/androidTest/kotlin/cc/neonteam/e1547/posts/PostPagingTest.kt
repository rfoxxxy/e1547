package cc.neonteam.e1547.posts

import androidx.paging.PagingSource
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.identity.IdentitySecrets
import cc.neonteam.e1547.core.storage.IdentitySummary
import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.probe.LoopbackServer
import cc.neonteam.e1547.probe.ProbeResponse
import e1547.api.ApiPost
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class PostPagingTest {
    @Test fun shortPagesContinueAndDuplicateIdsDoNotEndTheRawCatalog() = runBlocking {
        LoopbackServer { request ->
            val page = android.net.Uri.parse(request.path).getQueryParameter("page")?.toInt() ?: 1
            val records = when (page) { 1 -> listOf(41L); 2 -> listOf(41L, 42L); else -> emptyList() }
            ProbeResponse("{\"posts\":[${records.joinToString(",", transform = ::postJson)}]}".toByteArray())
        }.use { server ->
            val sessions = ApiSessionProvider()
            try {
                val session = sessions.replace(IdentitySummary("fixture", server.baseUrl, "", 0), IdentitySecrets())
                val delivered = mutableListOf<Long>()
                val source = PostPagingSource(session, sessions, "rating:s", 80, onPage = { _, posts -> delivered.addAll(posts.map { it.id }) })
                val first = source.load(PagingSource.LoadParams.Refresh(null, 80, false)) as PagingSource.LoadResult.Page
                assertEquals(2, first.nextKey)
                val second = source.load(PagingSource.LoadParams.Append(2, 80, false)) as PagingSource.LoadResult.Page
                assertEquals(listOf(42L), second.data.map { it.id })
                assertEquals(3, second.nextKey)
                val last = source.load(PagingSource.LoadParams.Append(3, 80, false)) as PagingSource.LoadResult.Page
                assertNull(last.nextKey)
                assertEquals(listOf(41L, 42L), delivered)
            } finally { sessions.invalidate() }
        }
    }

    @Test fun orderedPoolSkipsMissingIdsWithoutChangingServerReadingOrder(): Unit = runBlocking {
        LoopbackServer { request ->
            val uri = android.net.Uri.parse(request.path)
            if (uri.path == "/pools/9.json") ProbeResponse("{\"id\":9,\"name\":\"fixture\",\"post_ids\":[43,41,999,42]}".toByteArray())
            else {
                val ids = uri.getQueryParameter("tags").orEmpty().removePrefix("id:").split(',').mapNotNull(String::toLongOrNull).filter { it != 999L }.sorted()
                ProbeResponse("{\"posts\":[${ids.joinToString(",", transform = ::postJson)}]}".toByteArray())
            }
        }.use { server ->
            val sessions = ApiSessionProvider()
            try {
                val session = sessions.replace(IdentitySummary("fixture", server.baseUrl, "", 0), IdentitySecrets())
                val source = PostPagingSource(session, sessions, "pool:9", 2, onPage = { _, _ -> }, orderedPoolId = 9)
                val first = source.load(PagingSource.LoadParams.Refresh(null, 2, false)) as PagingSource.LoadResult.Page
                assertEquals(listOf(43L, 41L), first.data.map { it.id })
                val second = source.load(PagingSource.LoadParams.Append(2, 2, false)) as PagingSource.LoadResult.Page
                assertEquals(listOf(42L), second.data.map { it.id })
                assertEquals(3, second.nextKey)
                val last = source.load(PagingSource.LoadParams.Append(3, 2, false)) as PagingSource.LoadResult.Page
                assertNull(last.nextKey)
            } finally { sessions.invalidate() }
        }
    }

    @Test fun emptyTimelineGroupDoesNotHideLaterGroupsAndEndWaitsForAnEmptyRound(): Unit = runBlocking {
        val requests = mutableListOf<Pair<Int, String>>()
        LoopbackServer { request ->
            val uri = android.net.Uri.parse(request.path)
            val page = uri.getQueryParameter("page")!!.toInt()
            val tags = uri.getQueryParameter("tags").orEmpty()
            requests.add(page to tags)
            val posts = if (page == 1 && tags == "~second") listOf(42L) else emptyList()
            ProbeResponse("{\"posts\":[${posts.joinToString(",", transform = ::postJson)}]}".toByteArray())
        }.use { server ->
            val sessions = ApiSessionProvider()
            try {
                val session = sessions.replace(IdentitySummary("fixture", server.baseUrl, "", 0), IdentitySecrets())
                val source = PostPagingSource(session, sessions, "", 80, { _, _ -> }, timelineGroups = listOf(listOf("first"), listOf("second")))
                val one = source.load(PagingSource.LoadParams.Refresh(null, 80, false)) as PagingSource.LoadResult.Page
                assertEquals(2, one.nextKey); assertTrue(one.data.isEmpty())
                val two = source.load(PagingSource.LoadParams.Append(2, 80, false)) as PagingSource.LoadResult.Page
                assertEquals(listOf(42L), two.data.map { it.id }); assertEquals(3, two.nextKey)
                val three = source.load(PagingSource.LoadParams.Append(3, 80, false)) as PagingSource.LoadResult.Page
                assertEquals(4, three.nextKey)
                val four = source.load(PagingSource.LoadParams.Append(4, 80, false)) as PagingSource.LoadResult.Page
                assertNull(four.nextKey)
                assertEquals(listOf(1 to "~first", 1 to "~second", 2 to "~first", 2 to "~second"), requests)
            } finally { sessions.invalidate() }
        }
    }

    @Test fun galleryTracksItsSourceAndInvalidatesOnQueryOrIdentityRevisionChange() {
        val sessions = ApiSessionProvider()
        try {
            val session = sessions.replace(IdentitySummary("fixture", "http://127.0.0.1", "", 0), IdentitySecrets())
            val repository = PostsRepository()
            val first = ApiPost(41, null, null, emptyList())
            val next = first.copy(id = 42)
            var requested = 0
            repository.openViewer("home", session, "cat", listOf(first), 41, CatalogLoad()) { requested++ }
            assertNotNull(repository.claimViewer(session, 41, null))
            assertNull("An unrelated new post route must not inherit an old gallery", repository.claimViewer(session, 41, null))
            assertNotNull(repository.claimViewer(session, 41, "home"))
            repository.requestNext()
            assertEquals(1, requested)
            repository.updateCatalog("other-root", session, "dog", emptyList(), CatalogLoad())
            assertEquals(listOf(41L), repository.viewer.value?.posts?.map { it.id })
            repository.updateCatalog("home", session, "cat", listOf(first, next), CatalogLoad(exhausted = true))
            assertEquals(listOf(41L, 42L), repository.viewer.value?.posts?.map { it.id })
            repository.requestNext()
            assertEquals(1, requested)
            repository.updateCatalog("home", session, "dog", listOf(next), CatalogLoad())
            assertNull(repository.viewer.value)
            repository.openViewer("home", session, "cat", listOf(first), 41, CatalogLoad()) { requested++ }
            val edited = sessions.replace(session.identity.copy(revision = 1), IdentitySecrets())
            repository.updateCatalog("home", edited, "cat", listOf(first), CatalogLoad())
            assertNull(repository.viewer.value)
        } finally { sessions.invalidate() }
    }
}

private fun postJson(id: Long) = """{"id":$id,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":null,"width":640,"height":480},"preview":{"jpg":null}},"tags":{"general":["cat"]},"rating":"s","stats":{"score":{"total":20},"fav_count":0},"uploader_id":1,"pools":[],"flags":{"deleted":false}}"""
