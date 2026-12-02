package cc.neonteam.e1547.posts

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModelStore
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.identity.IdentitySecrets
import cc.neonteam.e1547.core.storage.IdentitySummary
import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.probe.LoopbackServer
import cc.neonteam.e1547.probe.ProbeResponse
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.junit.Assert.*
import org.junit.Test

class PostEditorTest {
    @Test fun failedSaveRetainsDraftAndRetryReconcilesThePost(): Unit = runBlocking {
        val fail = AtomicBoolean(true)
        val writes = AtomicInteger(0)
        val description = AtomicReference("original")
        LoopbackServer { request ->
            if (request.method == "PUT") {
                writes.incrementAndGet()
                if (fail.get()) ProbeResponse("{}".toByteArray(), status = "503 Unavailable")
                else { description.set("retained draft"); ProbeResponse("{}".toByteArray()) }
            } else ProbeResponse("""{"post":{"id":42,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":null,"width":640,"height":480},"preview":{"jpg":null}},"tags":{"general":["cat"]},"description":"${description.get()}","rating":"s","stats":{"score":{"total":20},"fav_count":0},"uploader_id":1,"pools":[],"flags":{"deleted":false}}}""".toByteArray())
        }.use { server ->
            val sessions = ApiSessionProvider()
            val repository = PostsRepository()
            val store = ViewModelStore()
            var coordinator: PostMutations? = null
            try {
                sessions.replace(IdentitySummary("fixture", server.baseUrl, "reader", 0), IdentitySecrets(apiKey = "test-key"))
                val model = withContext(Dispatchers.Main) {
                    val mutations = PostMutations(sessions, repository).also { coordinator = it }
                    PostEditorViewModel(sessions, repository, mutations, SavedStateHandle()).also { store.put("edit", it); it.initialize(42) }
                }
                withTimeout(10_000) { model.state.first { it.base != null && !it.loading } }
                withContext(Dispatchers.Main) { model.update { it.copy(description = "retained draft", reason = "fixture") }; model.save() }
                withTimeout(10_000) { model.state.first { it.error != null && !it.saving } }
                assertEquals("retained draft", model.state.value.draft.description)
                assertEquals("original", model.state.value.base?.description)
                assertFalse(model.state.value.saved)
                assertEquals(1, writes.get())
                fail.set(false)
                withContext(Dispatchers.Main) { model.save() }
                withTimeout(10_000) { model.state.first { it.saved && !it.saving } }
                assertEquals(2, writes.get())
                assertEquals("retained draft", repository.posts.value[42]?.description)
            } finally { withContext(Dispatchers.Main) { store.clear(); coordinator?.close(); sessions.invalidate() } }
        }
    }
}
