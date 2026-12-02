package cc.neonteam.e1547.posts

import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.identity.IdentitySecrets
import cc.neonteam.e1547.core.storage.IdentitySummary
import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.probe.LoopbackServer
import cc.neonteam.e1547.probe.ProbeResponse
import e1547.api.ApiPost
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.junit.Assert.*
import org.junit.Test

class PostMutationTest {
    @Test fun successfulFavoriteSurvivesOptionalVoteFailureAndOtherFailuresRollBack(): Unit = runBlocking {
        val favorite = AtomicBoolean(false)
        val vote = AtomicInteger(0)
        val scenario = AtomicReference("vote-failure")
        val paths = CopyOnWriteArrayList<String>()
        LoopbackServer { request ->
            paths += request.path
            val uri = android.net.Uri.parse(request.path)
            when {
                uri.path == "/favorites.json" -> { favorite.set(true); ProbeResponse("{}".toByteArray()) }
                uri.path == "/favorites/42.json" -> ProbeResponse("{}".toByteArray(), status = "503 Unavailable")
                uri.path == "/posts/42/votes.json" && scenario.get() == "vote-failure" -> ProbeResponse("{}".toByteArray(), status = "503 Unavailable")
                uri.path == "/posts/42/votes.json" -> {
                    val requested = uri.getQueryParameter("score")!!.toInt()
                    vote.set(if (vote.get() == requested && uri.getQueryParameter("no_unvote") == "false") 0 else requested)
                    ProbeResponse("{}".toByteArray())
                }
                else -> ProbeResponse("""{"post":{"id":42,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":null,"width":640,"height":480},"preview":{"jpg":null}},"tags":{"general":["cat"]},"rating":"s","stats":{"score":{"total":${20 + vote.get()}},"fav_count":${if (favorite.get()) 1 else 0},"vote":${vote.get()},"is_favorited":${favorite.get()}},"uploader_id":1,"pools":[],"flags":{"deleted":false}}}""".toByteArray())
            }
        }.use { server ->
            val sessions = ApiSessionProvider()
            val repository = PostsRepository()
            var mutations: PostMutations? = null
            try {
                val session = sessions.replace(IdentitySummary("fixture", server.baseUrl, "reader", 0), IdentitySecrets(apiKey = "test-key"))
                val base = ApiPost(42, null, null, emptyList(), score = 20)
                val initialVersion = repository.requestVersion(session)
                repository.acceptRemote(session, listOf(base), initialVersion)
                withContext(Dispatchers.Main) { mutations = PostMutations(sessions, repository); mutations!!.favorite(base, upvote = true) }
                val coordinator = requireNotNull(mutations)
                withTimeout(10_000) { coordinator.state.first { 42L !in it.busy && 42L in it.errors } }
                assertTrue(repository.current(session, base).favorited)
                assertEquals(1, repository.current(session, base).favoriteCount)
                assertEquals(20, repository.current(session, base).score)
                repository.acceptRemote(session, listOf(base), initialVersion)
                assertTrue("A pre-write response cannot undo the favorite", repository.current(session, base).favorited)
                withContext(Dispatchers.Main) { coordinator.favorite(repository.current(session, base), upvote = false) }
                withTimeout(10_000) { coordinator.state.first { 42L !in it.busy && 42L in it.errors } }
                assertTrue("Failed unfavorite rolls back", repository.current(session, base).favorited)
                scenario.set("")
                withContext(Dispatchers.Main) { coordinator.vote(repository.current(session, base), 1) }
                withTimeout(10_000) { coordinator.state.first { 42L !in it.busy } }
                assertEquals(1, repository.current(session, base).vote)
                assertEquals(21, repository.current(session, base).score)
                withContext(Dispatchers.Main) { coordinator.vote(repository.current(session, base), 1) }
                withTimeout(10_000) { coordinator.state.first { 42L !in it.busy } }
                assertEquals(0, repository.current(session, base).vote)
                assertEquals(20, repository.current(session, base).score)
                val before = paths.size
                withContext(Dispatchers.Main) { assertTrue(coordinator.edit(session, base, PostEdit.from(base))) }
                assertEquals("Unchanged editor save makes no request", before, paths.size)
            } finally { withContext(Dispatchers.Main) { mutations?.close(); sessions.invalidate() } }
        }
    }
    @Test fun acceptedFavoriteProvesStateAndUnknownReadsCannotUndoIt(): Unit = runBlocking {
        val writes = AtomicInteger()
        LoopbackServer { request ->
            if (request.method != "GET") { writes.incrementAndGet(); ProbeResponse("{}".toByteArray()) }
            else ProbeResponse("""{"post":{"id":42,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":null,"width":640,"height":480},"preview":{"jpg":null}},"tags":{"general":["cat"]},"rating":"s","stats":{"score":{"total":20},"fav_count":1},"uploader_id":1,"pools":[],"flags":{"deleted":false}}}""".toByteArray())
        }.use { server ->
            val sessions = ApiSessionProvider(); val repository = PostsRepository(); var mutations: PostMutations? = null
            try {
                val session = sessions.replace(IdentitySummary("fixture", server.baseUrl, "reader", 0), IdentitySecrets(apiKey = "test-key"))
                val unknown = ApiPost(42, null, null, emptyList(), favorited = false, favoriteStateKnown = false)
                val version = repository.requestVersion(session)
                repository.acceptRemote(session, listOf(unknown.copy(favorited = true)), version)
                repository.acceptRemote(session, listOf(unknown), version)
                assertFalse("Unknown-to-unknown keeps the incoming display fallback", repository.current(session, unknown).favorited)
                withContext(Dispatchers.Main) { mutations = PostMutations(sessions, repository); mutations!!.favorite(unknown, false) }
                withTimeout(10_000) { requireNotNull(mutations).state.first { 42L !in it.busy } }
                assertEquals(1, writes.get())
                val accepted = repository.current(session, unknown)
                assertTrue(accepted.favorited); assertTrue(accepted.favoriteStateKnown)
                repository.acceptRemote(session, listOf(unknown.copy(score = 99)), repository.requestVersion(session))
                assertTrue(repository.current(session, unknown).favorited)
                assertTrue(repository.current(session, unknown).favoriteStateKnown)
                assertEquals(99, repository.current(session, unknown).score)
            } finally { withContext(Dispatchers.Main) { mutations?.close(); sessions.invalidate() } }
        }
    }

}
