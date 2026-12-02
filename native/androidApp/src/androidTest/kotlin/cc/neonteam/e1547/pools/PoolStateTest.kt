package cc.neonteam.e1547.pools

import android.content.Context
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.files.DownloadService
import cc.neonteam.e1547.core.files.MediaExporter
import cc.neonteam.e1547.core.identity.IdentityRepository
import cc.neonteam.e1547.core.identity.IdentitySecrets
import cc.neonteam.e1547.core.identity.SecretVault
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.follows.FollowRepository
import cc.neonteam.e1547.feature.history.HistoryRepository
import cc.neonteam.e1547.feature.pools.PoolsViewModel
import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.feature.tasks.*
import cc.neonteam.e1547.probe.LoopbackServer
import cc.neonteam.e1547.probe.ProbeResponse
import java.io.File
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.junit.Assert.*
import org.junit.Test

class PoolStateTest {
    @Test fun linkedPoolFiltersReachTheRequestAndSavedStateWithoutBlankValues() = withFixture {
        val filters = linkedMapOf("search[name_matches]" to "otter & fox + 雪", "search[description_matches]" to "chapter 1",
            "search[creator_name]" to "artist_name", "search[is_active]" to "false", "search[category]" to "series",
            "search[order]" to "post_count", "search[unused]" to " ")
        val expected = filters.filterValues(String::isNotBlank)
        val saved = SavedStateHandle()
        val model = pools(saved)
        main { model.initialize(null, filters) }
        assertEquals(expected, model.query.value)
        withTimeout(10_000) { model.state.first { it.end && !it.loading } }
        val request = android.net.Uri.parse(requests.last { it.startsWith("/pools.json") })
        assertEquals(expected, request.queryParameterNames.filter { it.startsWith("search[") }.associateWith { request.getQueryParameter(it) })
        assertEquals(expected, main { saved.get<Map<String, String>>("filters") })
    }

    @Test fun restoredFiltersWinOverTheOriginalLinkIncludingAnExplicitlyClearedSearch() = withFixture {
        val initial = mapOf("search[name_matches]" to "original")
        for (restored in listOf(hashMapOf("search[description_matches]" to "edited"), hashMapOf())) {
            val model = pools(SavedStateHandle(mapOf("filters" to restored)))
            main { model.initialize(null, initial) }
            assertEquals(restored, model.query.value)
        }
    }

    @Test fun aFreshPoolStartsComicAndRestoredLayoutBelongsOnlyToItsRoute() = withFixture {
        globals.postLayout(PostLayout.MASONRY)
        val saved = SavedStateHandle()
        val reader = posts(saved, "pool")
        assertEquals(PostLayout.COMIC, reader.poolLayout.value)
        main { reader.layout(PostLayout.SQUARE) }
        assertEquals(PostLayout.SQUARE, reader.poolLayout.value)
        val restored = SavedStateHandle(main { saved.keys().associateWith { saved.get<Any?>(it) } })
        assertEquals(PostLayout.SQUARE, posts(restored, "pool").poolLayout.value)
        assertEquals(PostLayout.COMIC, posts(SavedStateHandle(), "pool").poolLayout.value)
    }

    @Test fun poolLayoutWritesStayLocalAndHomeStillWritesTheGlobalPreference() = withFixture {
        globals.postLayout(PostLayout.MASONRY)
        val reader = posts(SavedStateHandle(), "pool")
        main { reader.layout(PostLayout.SQUARE) }
        // A queued preference edit completes after any preceding layout write.
        globals.tileSize(180)
        assertEquals(PostLayout.MASONRY, globals.settings.first().postLayout)
        assertEquals(PostLayout.SQUARE, reader.poolLayout.value)
        val home = posts(SavedStateHandle(), "home")
        main { home.layout(PostLayout.COMIC) }
        globals.tileSize(190)
        assertEquals(PostLayout.COMIC, globals.settings.first().postLayout)
    }

    @Test fun successfulPoolMetadataStillRecordsThePoolHistoryItem() = withFixture {
        val model = pools(SavedStateHandle())
        main { model.initialize(9) }
        withTimeout(10_000) { model.state.first { it.pool?.id == 9L && !it.loading } }
        val item = withTimeout(10_000) { history.observe(owner).first { rows -> rows.any { it.type == "POOLS" } } }.first { it.type == "POOLS" }
        assertEquals("ITEMS", item.category)
        assertEquals("${server.baseUrl}/pools/9", item.link)
    }

    @Test fun aCoverWhoseLookupFailedIsAskedAgainByTheNextPage() = withFixture {
        var coverLookups = 0
        respond = { path ->
            val uri = android.net.Uri.parse(path)
            when (uri.path) {
                "/pools.json" -> ProbeResponse(when (uri.getQueryParameter("page")) {
                    "1" -> """[{"id":1,"name":"first","description":"","post_ids":[10],"post_count":1,"is_active":true}]"""
                    "2" -> """[{"id":2,"name":"second","description":"","post_ids":[],"post_count":0,"is_active":true}]"""
                    else -> "[]" }.toByteArray())
                "/posts.json" -> if (++coverLookups == 1) ProbeResponse("{}".toByteArray(), status = "500 Internal Server Error")
                    else ProbeResponse("""{"posts":[{"id":10,"files":{"meta":{"ext":"jpg","size":32,"has_sample":false},"original":{"url":null,"width":640,"height":480},"preview":{"jpg":null}},"tags":{"general":["cat"]},"rating":"s","stats":{"score":{"total":1},"fav_count":0},"uploader_id":1,"pools":[1],"flags":{"deleted":false}}]}""".toByteArray())
                else -> null
            }
        }
        val model = pools(SavedStateHandle())
        main { model.initialize(null) }
        withTimeout(10_000) { model.state.first { it.page == 1 && !it.loading } }
        withTimeout(10_000) { while (requests.none { it.startsWith("/posts.json") }) delay(20) }
        main { model.load() }
        withTimeout(10_000) { model.state.first { it.page == 2 && !it.loading } }
        withTimeoutOrNull(5_000) { while (model.state.value.covers.isEmpty()) delay(20) }
        assertEquals("The first page's failed cover is fetched with the next page", setOf(10L), model.state.value.covers.keys)
    }

    private fun withFixture(block: suspend PoolFixture.() -> Unit) = runBlocking {
        val fixture = PoolFixture()
        try { fixture.initialize(); fixture.block() } finally { fixture.close() }
    }
}

private class PoolFixture {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    val owner = "pool-state-${UUID.randomUUID()}"
    private val file = File(context.cacheDir, "$owner.preferences_pb")
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val database = AppDatabase.open(context, "$owner.db")
    val globals = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
    val sessions = ApiSessionProvider()
    private val identities = IdentityRepository(database.identities(), SecretVault(), globals)
    private val repository = PostsRepository()
    private val mutations = PostMutations(sessions, repository)
    private val follows = FollowRepository(database)
    val history = HistoryRepository(database)
    private val models = ViewModelStore()
    private var next = 0
    val requests = CopyOnWriteArrayList<String>()
    /** Overrides the default fixture body for a path; null falls back to it. */
    @Volatile var respond: (String) -> ProbeResponse? = { null }
    val server = LoopbackServer { request ->
        requests.add(request.path)
        respond(request.path)?.let { return@LoopbackServer it }
        val body = when (android.net.Uri.parse(request.path).path) {
            "/pools/9.json" -> """{"id":9,"name":"fixture_pool","description":"Pool description","post_ids":[],"post_count":0,"is_active":true}"""
            "/posts.json" -> """{"posts":[]}"""
            else -> "[]"
        }
        ProbeResponse(body.toByteArray())
    }
    suspend fun initialize() {
        database.identities().create(IdentityRecord(owner, server.baseUrl, encryptedSecrets = byteArrayOf(1)), AccountPreferences(owner))
        main { sessions.replace(IdentitySummary(owner, server.baseUrl, "", 0), IdentitySecrets()) }
    }
    fun pools(saved: SavedStateHandle) = main {
        PoolsViewModel(sessions, saved, identities, history, globals).also { models.put("pools-${next++}", it) }
    }
    fun posts(saved: SavedStateHandle, mode: String) = main {
        val exporter = MediaExporter(context)
        val tasks = TaskRepository(database, globals, exporter, TaskRunner(database, identities, globals,
            DownloadService(context), exporter, PostWriteLocks(), sessions, repository), TaskScheduler(context))
        PostsViewModel(sessions, identities, repository, globals, saved, follows, history, mutations, tasks).also {
            models.put("posts-${next++}", it); it.initialize(mode, if (mode == "pool") "9" else "")
        }
    }
    suspend fun close() {
        main { models.clear(); mutations.close(); sessions.invalidate() }
        server.close(); database.close(); context.deleteDatabase("$owner.db")
        scope.cancel(); scope.coroutineContext.job.join(); file.delete()
    }
}

private fun <T> main(block: () -> T): T {
    var result: Result<T>? = null
    InstrumentationRegistry.getInstrumentation().runOnMainSync { result = runCatching(block) }
    return requireNotNull(result).getOrThrow()
}
