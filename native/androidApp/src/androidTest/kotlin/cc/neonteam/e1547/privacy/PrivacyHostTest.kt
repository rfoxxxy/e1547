package cc.neonteam.e1547.privacy

import android.app.Activity
import androidx.activity.compose.setContent
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.emptyPreferences
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.privacy.*
import cc.neonteam.e1547.core.storage.GlobalPreferences
import cc.neonteam.e1547.feature.privacy.PrivacyHost
import cc.neonteam.e1547.probe.MediaProbeActivity
import cc.neonteam.e1547.theme.E1547Theme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class PrivacyHostTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()
    private var clock = 0L
    @Test fun pinGateHidesContentSemanticsAndKeepsItsStateAfterBackgroundRelock() {
        val policy = PrivacyPolicy(pin = PinVerifier.create("1234"))
        val controller = PrivacyController(object : PrivacyPolicyStorage {
            override fun read() = policy
            override fun write(policy: PrivacyPolicy) = Unit
        }, object : PrivacyAuthenticator {
            override fun available() = false
            override suspend fun authenticate(activity: Activity?, title: String) = throw PrivacyException(PrivacyError.UNAVAILABLE)
            override fun cancel() = Unit
        }, GlobalPreferences(object : DataStore<Preferences> {
            private val values = MutableStateFlow(emptyPreferences())
            override val data: Flow<Preferences> = values
            override suspend fun updateData(transform: suspend (t: Preferences) -> Preferences): Preferences = transform(values.value).also { values.value = it }
        }), Dispatchers.Main.immediate, Dispatchers.IO, Dispatchers.Default, {}, { clock })
        try {
            compose.runOnUiThread {
                compose.activity.setContent { E1547Theme {
                    PrivacyHost(controller) {
                        var count by remember { mutableIntStateOf(0) }
                        Button(onClick = { count++ }) { Text("private-content-$count") }
                    }
                } }
            }
            compose.waitUntil(10_000) { controller.state.value.storageLoaded }
            assertFalse(controller.unlocked)
            compose.onNodeWithText("private-content-0").assertDoesNotExist()
            unlock()
            compose.waitUntil(10_000) { controller.unlocked }
            compose.onNodeWithText("private-content-0").performClick()
            compose.runOnUiThread {
                controller.onBackground(); assertTrue(controller.unlocked)
                clock += PrivacyController.RELOCK_AFTER_MS; controller.onForeground(); assertFalse(controller.unlocked)
            }
            compose.waitForIdle()
            compose.onNodeWithText("private-content-1").assertDoesNotExist()
            unlock()
            compose.waitUntil(10_000) { controller.unlocked }
            compose.onNodeWithText("private-content-1").performClick()
        } finally { compose.runOnUiThread { controller.close() } }
    }
    private fun unlock() {
        compose.onNode(hasSetTextAction()).performTextInput("1234")
        compose.onNodeWithText(compose.activity.getString(R.string.privacy_unlock)).performClick()
    }
}
