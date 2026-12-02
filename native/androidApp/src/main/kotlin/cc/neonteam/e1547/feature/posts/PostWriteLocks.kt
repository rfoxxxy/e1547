package cc.neonteam.e1547.feature.posts

import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** Direct edits and durable queue mutations share the same per-account/post serialization boundary. */
@Singleton
class PostWriteLocks @Inject constructor() {
    private class Entry(val mutex: Mutex = Mutex(), var users: Int = 0)
    private val entries = mutableMapOf<Pair<String, Long>, Entry>()
    suspend fun <T> run(identityId: String, postId: Long, block: suspend () -> T): T {
        val key = identityId to postId
        val entry = synchronized(entries) { entries.getOrPut(key) { Entry() }.also { it.users++ } }
        try { return entry.mutex.withLock { block() } }
        finally { synchronized(entries) { if (--entry.users == 0) entries.remove(key) } }
    }
}
