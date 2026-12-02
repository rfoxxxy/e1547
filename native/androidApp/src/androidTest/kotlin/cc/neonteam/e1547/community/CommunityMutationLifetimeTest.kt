package cc.neonteam.e1547.community

import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.identity.IdentitySecrets
import cc.neonteam.e1547.core.storage.IdentitySummary
import cc.neonteam.e1547.feature.community.CommunityMutations
import cc.neonteam.e1547.feature.posts.PostsRepository
import e1547.api.StatusResponse
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test

class CommunityMutationLifetimeTest {
    @Test fun leavingOneEditorDoesNotCancelItsWriteOrDiscardALaterDraftForTheSameTarget(): Unit = runBlocking {
        val sessions = ApiSessionProvider()
        val session = sessions.replace(IdentitySummary("fixture", "https://example.invalid", "reader", 0), IdentitySecrets(apiKey = "fixture"))
        val coordinator = withContext(Dispatchers.Main) { CommunityMutations(sessions, PostsRepository()) }
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val sent = mutableListOf<String>()
        try {
            supervisorScope {
                val first = async(Dispatchers.Main) { coordinator.submit("comment:42", session) {
                    started.complete(Unit); release.await(); sent += "first draft"; StatusResponse(statusCode = 201)
                } }
                withTimeout(5_000) { started.await() }
                first.cancel() // The first editor leaves while the application-owned write continues.
                val second = async(Dispatchers.Main) { coordinator.submit("comment:42", session) {
                    sent += "second draft"; StatusResponse(statusCode = 202)
                } }
                release.complete(Unit)
                assertEquals(202, withTimeout(5_000) { second.await() }.statusCode)
                assertEquals(listOf("first draft", "second draft"), sent)
            }
        } finally { withContext(Dispatchers.Main) { coordinator.close(); sessions.invalidate() } }
    }
}
