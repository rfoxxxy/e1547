package cc.neonteam.e1547.posts

import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.identity.IdentitySecrets
import cc.neonteam.e1547.core.storage.IdentitySummary
import cc.neonteam.e1547.feature.posts.PostsRepository
import e1547.api.ApiPost
import org.junit.Assert.*
import org.junit.Test

class PostWriteFenceTest {
    @Test fun readsStartedDuringAWriteCannotUndoItBeforeOrAfterCompletion() {
        val sessions = ApiSessionProvider()
        val session = sessions.replace(IdentitySummary("fixture", "https://example.invalid", "reader", 0), IdentitySecrets(apiKey = "fixture"))
        try {
            val repository = PostsRepository()
            val post = ApiPost(id = 42, fileUrl = null, previewUrl = null, mediaVariants = emptyList())
            val initial = repository.requestVersion(session)
            repository.acceptRemote(session, listOf(post), initial)
            repository.beginWrite(session, 42)
            repository.change(session, post) { it.copy(favorited = true, favoriteCount = 1) }
            val during = repository.requestVersion(session)
            repository.acceptRemote(session, listOf(post), during)
            assertTrue(repository.current(session, post).favorited)
            repository.endWrite(session, 42)
            repository.acceptRemote(session, listOf(post), during)
            assertTrue(repository.current(session, post).favorited)
            val after = repository.requestVersion(session)
            repository.acceptRemote(session, listOf(post.copy(favorited = true, favoriteCount = 1, commentCount = 2)), after)
            assertEquals(2, repository.current(session, post).commentCount)
            assertTrue(repository.current(session, post).favorited)
        } finally { sessions.invalidate() }
    }
}
