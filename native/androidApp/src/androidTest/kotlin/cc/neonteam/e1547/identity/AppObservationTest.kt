package cc.neonteam.e1547.identity

import android.content.Context
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import cc.neonteam.e1547.AppError
import cc.neonteam.e1547.AppViewModel
import cc.neonteam.e1547.core.api.ApiSessionProvider
import cc.neonteam.e1547.core.identity.*
import cc.neonteam.e1547.core.media.CacheService
import cc.neonteam.e1547.core.storage.*
import java.io.File
import java.io.IOException
import java.util.UUID
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import org.junit.Assert.*
import org.junit.Test

class AppObservationTest {
    @Test fun pendingLinksAndSettingsContinueWhileSecretsWaitAndAfterTransientFailure(): Unit = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val name = "observation-${UUID.randomUUID()}"
        val file = File(context.cacheDir, "$name.preferences_pb")
        val storageScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val preferences = GlobalPreferences(PreferenceDataStoreFactory.create(scope = storageScope, produceFile = { file }))
        val database = AppDatabase.open(context, "$name.db")
        val sessions = ApiSessionProvider()
        val models = ViewModelStore()
        val vault = SecretVault()
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val real = database.identities()
        val delayed = object : ForwardingIdentityDao(real) {
            var first = true
            override suspend fun identity(id: String): IdentityRecord? {
                if (first) {
                    first = false
                    started.complete(Unit)
                    release.await()
                    throw IOException("transient test read")
                }
                return real.identity(id)
            }
        }
        try {
            real.create(IdentityRecord("fixture", "http://127.0.0.1:9", encryptedSecrets = vault.seal("fixture", IdentitySecrets())), AccountPreferences("fixture"))
            preferences.activate("fixture")
            preferences.finishOnboarding()
            val identities = IdentityRepository(delayed, vault, preferences)
            val follows = cc.neonteam.e1547.feature.follows.FollowSync(database, identities)
            val tasks = cc.neonteam.e1547.feature.tasks.TaskRunner(database, identities, preferences, cc.neonteam.e1547.core.files.DownloadService(context),
                cc.neonteam.e1547.core.files.MediaExporter(context), cc.neonteam.e1547.feature.posts.PostWriteLocks(), sessions, cc.neonteam.e1547.feature.posts.PostsRepository())
            val backup = cc.neonteam.e1547.feature.settings.BackupService(context, database, preferences, vault, sessions, follows, tasks)
            val model = withContext(Dispatchers.Main) {
                AppViewModel(identities, preferences, sessions, CacheService(context, cc.neonteam.e1547.core.files.ShareCache(context)), SavedStateHandle(), follows, backup)
                    .also { models.put("app", it) }
            }
            val links = mutableListOf<String?>()
            val observer = launch(Dispatchers.Main) { model.pendingLink.collect { links.add(it) } }
            withTimeout(10_000) { started.await() }
            preferences.retainLink("http://127.0.0.1:9/posts/1000")
            preferences.theme(ThemeMode.DARK)
            withTimeout(10_000) { model.state.first { it.settings.theme == ThemeMode.DARK && it.settings.pendingLink != null } }
            preferences.retainLink("http://127.0.0.1:9/forum_topics/1140")
            withTimeout(10_000) { model.pendingLink.first { it?.endsWith("/1140") == true } }
            assertFalse(release.isCompleted)
            release.complete(Unit)
            withTimeout(10_000) { model.state.first { it.error == AppError.STORAGE } }
            preferences.theme(ThemeMode.LIGHT)
            withTimeout(10_000) { model.state.first { it.settings.theme == ThemeMode.LIGHT } }
            withContext(Dispatchers.Main) { model.retry() }
            withTimeout(10_000) { sessions.session.first { it?.identity?.id == "fixture" } }
            // An older route finishing cannot erase the later intent; the latest still drains.
            model.consumeLink("http://127.0.0.1:9/posts/1000")
            assertEquals("http://127.0.0.1:9/forum_topics/1140", preferences.settings.first().pendingLink)
            model.consumeLink("http://127.0.0.1:9/forum_topics/1140")
            withTimeout(10_000) { model.pendingLink.first { it == null } }
            assertNull(preferences.settings.first().pendingLink)
            observer.cancelAndJoin()
        } finally {
            withContext(Dispatchers.Main) { models.clear(); sessions.invalidate() }
            storageScope.cancel(); storageScope.coroutineContext.job.join()
            database.close(); context.deleteDatabase("$name.db"); file.delete()
        }
    }
    @Test fun cancelledRestoreUnblocksAndReconnectsTheUnchangedIdentity(): Unit = runBlocking {
        withRestoreModel(delayCredentials = false) { _, _, sessions, _, backup, runner, _, _ ->
            val first = withTimeout(10_000) { sessions.session.first { it != null } }!!
            val snapshot = backup.snapshot()
            val held = CompletableDeferred<Unit>(); val release = CompletableDeferred<Unit>()
            val blocker = launch(Dispatchers.Default) { runner.maintenance { held.complete(Unit); release.await() } }
            held.await()
            val restore = launch(Dispatchers.Default) { backup.restore(snapshot) }
            try {
                withTimeout(10_000) { backup.state.first { it.busy } }
                withTimeout(10_000) { sessions.session.first { it == null } }
                restore.cancelAndJoin()
                assertFalse(backup.state.value.blocked)
                val restored = withTimeout(10_000) { sessions.session.first { it != null && it.generation > first.generation } }!!
                assertEquals(first.identity, restored.identity)
            } finally { release.complete(Unit); blocker.join() }
        }
    }

    @Test fun credentialsReadStartedBeforeRestoreCannotReopenTheRemovedOwner(): Unit = runBlocking {
        withRestoreModel(delayCredentials = true) { db, _, sessions, _, backup, _, started, release ->
            started.await()
            val seen = java.util.concurrent.CopyOnWriteArrayList<String>()
            val collector = launch(Dispatchers.Main) { sessions.session.filterNotNull().collect { seen += it.identity.id } }
            val before = db.identities().summaries().single().id
            assertTrue(backup.restore(backup.snapshot()))
            val after = db.identities().summaries().single().id
            assertNotEquals(before, after)
            release.complete(Unit)
            withTimeout(10_000) { sessions.session.first { it?.identity?.id == after } }
            assertFalse("A late credential read must not reopen the deleted transport", before in seen)
            collector.cancelAndJoin()
        }
    }

    private suspend fun withRestoreModel(delayCredentials: Boolean,
        block: suspend (AppDatabase, GlobalPreferences, ApiSessionProvider, AppViewModel, cc.neonteam.e1547.feature.settings.BackupService,
            cc.neonteam.e1547.feature.tasks.TaskRunner, CompletableDeferred<Unit>, CompletableDeferred<Unit>) -> Unit) {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val name = "restore-observation-${UUID.randomUUID()}"; val file = File(context.cacheDir, "$name.preferences_pb")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val preferences = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
        val db = AppDatabase.open(context, "$name.db"); val sessions = ApiSessionProvider(); val vault = SecretVault(); val models = ViewModelStore()
        val started = CompletableDeferred<Unit>(); val release = CompletableDeferred<Unit>()
        val real = db.identities()
        val delayed = object : ForwardingIdentityDao(real) {
            var first = delayCredentials
            override suspend fun identity(id: String): IdentityRecord? {
                val captured = real.identity(id)
                if (first) { first = false; started.complete(Unit); withContext(NonCancellable) { release.await() } }
                return captured
            }
        }
        try {
            real.create(IdentityRecord("original", "http://127.0.0.1:9", encryptedSecrets = vault.seal("original", IdentitySecrets(headers = mapOf("X-Test" to "original")))), AccountPreferences("original"))
            preferences.activate("original"); preferences.finishOnboarding()
            val identities = IdentityRepository(delayed, vault, preferences)
            val follows = cc.neonteam.e1547.feature.follows.FollowSync(db, identities)
            val tasks = cc.neonteam.e1547.feature.tasks.TaskRunner(db, identities, preferences, cc.neonteam.e1547.core.files.DownloadService(context),
                cc.neonteam.e1547.core.files.MediaExporter(context), cc.neonteam.e1547.feature.posts.PostWriteLocks(), sessions, cc.neonteam.e1547.feature.posts.PostsRepository())
            val backup = cc.neonteam.e1547.feature.settings.BackupService(context, db, preferences, vault, sessions, follows, tasks)
            val model = withContext(Dispatchers.Main) { AppViewModel(identities, preferences, sessions, CacheService(context, cc.neonteam.e1547.core.files.ShareCache(context)), SavedStateHandle(), follows, backup).also { models.put("app", it) } }
            block(db, preferences, sessions, model, backup, tasks, started, release)
        } finally {
            release.complete(Unit)
            withContext(Dispatchers.Main) { models.clear(); sessions.invalidate() }
            scope.cancel(); scope.coroutineContext.job.join(); db.close(); context.deleteDatabase("$name.db"); file.delete()
        }
    }

}

private open class ForwardingIdentityDao(private val delegate: IdentityDao) : IdentityDao() {
    override fun observeIdentities() = delegate.observeIdentities()
    override suspend fun summaries() = delegate.summaries()
    override suspend fun matches(id: String, host: String, username: String, revision: Long) = delegate.matches(id, host, username, revision)
    override suspend fun identity(id: String) = delegate.identity(id)
    override suspend fun preferences(id: String) = delegate.preferences(id)
    override fun observePreferences(id: String) = delegate.observePreferences(id)
    override fun observeProfile(id: String) = delegate.observeProfile(id)
    override suspend fun insertIdentity(identity: IdentityRecord) = delegate.insertIdentity(identity)
    override suspend fun insertPreferences(preferences: AccountPreferences) = delegate.insertPreferences(preferences)
    override suspend fun updateIdentity(identity: IdentityRecord) = delegate.updateIdentity(identity)
    override suspend fun updatePreferences(preferences: AccountPreferences) = delegate.updatePreferences(preferences)
    override suspend fun upsertProfile(profile: AccountProfile) = delegate.upsertProfile(profile)
    override suspend fun clearProfile(id: String) = delegate.clearProfile(id)
    override suspend fun deleteIdentity(id: String) = delegate.deleteIdentity(id)
}
