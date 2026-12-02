package cc.neonteam.e1547.community

import android.content.Context
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import cc.neonteam.e1547.AppError
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.identity.*
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.community.*
import cc.neonteam.e1547.feature.posts.PostsRepository
import cc.neonteam.e1547.probe.*
import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.junit.Assert.*
import org.junit.Test

class CommunityEditorTest {
    private val comment = """{"id":1077,"post_id":1000,"creator_id":42,"creator_name":"reader","body":"original","score":0}"""
    private val reply = """{"id":1224,"topic_id":77,"creator_id":42,"creator_name":"reader","body":"original"}"""
    private suspend fun withModel(server: LoopbackServer, target: MessageTarget, level: Int = 20, block: suspend (MessageEditorViewModel, ApiSessionProvider) -> Unit) {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val name = "community-${UUID.randomUUID()}.db"
        val database = AppDatabase.open(context, name)
        val sessions = ApiSessionProvider()
        val store = ViewModelStore()
        var mutations: CommunityMutations? = null
        try {
            database.identities().create(IdentityRecord("fixture", server.baseUrl, "reader", byteArrayOf(1)), AccountPreferences("fixture"))
            database.identities().upsertProfile(AccountProfile("fixture", 42, "reader", null, false, level, if (level >= 70) "Moderator" else "Member"))
            val identities = IdentityRepository(database.identities(), SecretVault(), GlobalPreferences(context))
            val model = withContext(Dispatchers.Main) {
                sessions.replace(IdentitySummary("fixture", server.baseUrl, "reader", 0), IdentitySecrets(apiKey = "test-key"))
                val coordinator = CommunityMutations(sessions, PostsRepository()).also { mutations = it }
                MessageEditorViewModel(sessions, coordinator, SavedStateHandle(), identities).also { store.put("editor", it); it.initialize(target) }
            }
            block(model, sessions)
        } finally {
            withContext(Dispatchers.Main) { store.clear(); mutations?.close(); sessions.invalidate() }
            database.close(); context.deleteDatabase(name)
        }
    }
    @Test fun challengeRecoveryKeepsAnEditDraftAndRequiresExplicitRetry(): Unit = runBlocking {
        val writes = AtomicInteger()
        LoopbackServer { request ->
            if (request.method == "PATCH") {
                writes.incrementAndGet()
                if (request.headers["cookie"] != "cf_clearance=fixture") ProbeResponse("<html>challenge</html>".toByteArray(), "text/html", "403 Forbidden", mapOf("cf-mitigated" to "challenge"))
                else { assertTrue(request.body.toString(Charsets.UTF_8).contains("retained 🦊 draft")); ProbeResponse("{}".toByteArray()) }
            } else ProbeResponse(comment.toByteArray())
        }.use { server -> withModel(server, MessageTarget(false, 1000, editId = 1077)) { model, sessions ->
            withTimeout(10_000) { model.state.first { it.ready && !it.loading } }
            withContext(Dispatchers.Main) { model.text("retained 🦊 draft"); model.save() }
            withTimeout(10_000) { model.state.first { it.error == AppError.CHALLENGE && !it.saving } }
            assertEquals(1, writes.get())
            withContext(Dispatchers.Main) { sessions.replace(sessions.session.value!!.identity.copy(revision = 1), IdentitySecrets(apiKey = "test-key", cookie = "cf_clearance=fixture")) }
            withTimeout(10_000) { model.state.first { it.ready && !it.loading && it.error == null } }
            assertEquals("retained 🦊 draft", model.state.value.text); assertEquals(1, writes.get())
            withContext(Dispatchers.Main) { model.save() }
            withTimeout(10_000) { model.state.first { it.saved && !it.saving } }
            assertEquals(2, writes.get())
        } }
    }
    @Test fun missingEditNeverFallsBackToCreatingANewMessage(): Unit = runBlocking {
        val writes = AtomicInteger()
        LoopbackServer { request ->
            if (request.method != "GET") writes.incrementAndGet()
            ProbeResponse("{}".toByteArray(), status = "404 Not Found")
        }.use { server -> withModel(server, MessageTarget(false, 1000, editId = 999)) { model, _ ->
            withTimeout(10_000) { model.state.first { it.error == AppError.NOT_FOUND && !it.loading } }
            withContext(Dispatchers.Main) { model.text("draft"); model.save() }
            assertFalse(model.state.value.ready); assertFalse(model.state.value.saving); assertEquals(0, writes.get())
        } }
    }
    @Test fun lockedTopicPreventsMemberCreateAndOwnEdit(): Unit = runBlocking {
        val writes = AtomicInteger()
        LoopbackServer { request ->
            if (request.method != "GET") writes.incrementAndGet()
            ProbeResponse(if (request.path.startsWith("/forum_topics")) """{"id":77,"title":"Locked","creator_id":42,"is_locked":true}""".toByteArray() else reply.toByteArray())
        }.use { server ->
            listOf(MessageTarget(true, 77), MessageTarget(true, 77, editId = 1224)).forEach { target -> withModel(server, target) { model, _ ->
                withTimeout(10_000) { model.state.first { it.ready && !it.loading } }
                assertTrue(model.state.value.locked)
                withContext(Dispatchers.Main) { model.text("draft"); model.save() }
                assertFalse(model.state.value.saving); assertEquals(0, writes.get())
            } }
        }
    }
    @Test fun currentModeratorLevelCanSubmitOwnEditInALockedTopic(): Unit = runBlocking {
        val writes = AtomicInteger()
        LoopbackServer { request ->
            if (request.method == "PATCH") { writes.incrementAndGet(); ProbeResponse("{}".toByteArray()) }
            else ProbeResponse(if (request.path.startsWith("/forum_topics")) """{"id":77,"title":"Locked","creator_id":42,"is_locked":true}""".toByteArray() else reply.toByteArray())
        }.use { server -> withModel(server, MessageTarget(true, 77, editId = 1224), level = 70) { model, _ ->
            withTimeout(10_000) { model.state.first { it.ready && !it.loading } }
            assertFalse(model.state.value.locked)
            withContext(Dispatchers.Main) { model.text("moderator edit"); model.save() }
            withTimeout(10_000) { model.state.first { it.saved && !it.saving } }
            assertEquals(1, writes.get())
        } }
    }
}
