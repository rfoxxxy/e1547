package cc.neonteam.e1547.identity

import android.content.Context
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import cc.neonteam.e1547.core.storage.*
import java.io.File
import java.util.UUID
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class GlobalPreferencesTest {
    @Test fun completionThemeAccountAndIncomingLinkSurviveStoreRestart() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val file = File(context.cacheDir, "preferences-${UUID.randomUUID()}.preferences_pb")
        var scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        try {
            var store = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
            assertFalse(store.settings.first().onboarded)
            assertEquals(ThemeMode.SYSTEM, store.settings.first().theme)
            store.activate("identity-two")
            store.theme(ThemeMode.DARK)
            store.retainLink("https://e926.net/posts/42")
            store.finishOnboarding()
            scope.cancel()
            scope.coroutineContext.job.join()
            scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
            store = GlobalPreferences(PreferenceDataStoreFactory.create(scope = scope, produceFile = { file }))
            val restored = store.settings.first()
            assertTrue(restored.onboarded)
            assertEquals("identity-two", restored.activeIdentity)
            assertEquals(ThemeMode.DARK, restored.theme)
            assertEquals("https://e926.net/posts/42", restored.pendingLink)
            // A stale screen cannot consume a newer incoming intent.
            store.retainLink("https://e926.net/posts/43")
            store.consumeLink("https://e926.net/posts/42")
            assertEquals("https://e926.net/posts/43", store.settings.first().pendingLink)
        } finally {
            scope.cancel()
            scope.coroutineContext.job.join()
            file.delete()
        }
    }
}
