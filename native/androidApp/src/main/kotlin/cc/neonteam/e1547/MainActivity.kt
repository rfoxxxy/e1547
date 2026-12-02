package cc.neonteam.e1547

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import dagger.hilt.android.AndroidEntryPoint
import javax.inject.Inject
import cc.neonteam.e1547.core.privacy.PrivacyController
import cc.neonteam.e1547.core.privacy.PrivacyWindowPolicy
import cc.neonteam.e1547.core.privacy.windowPolicy
import cc.neonteam.e1547.core.logs.AppLog
import cc.neonteam.e1547.core.logs.DiagnosticLevel
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonPrimitive

@AndroidEntryPoint
class MainActivity : ComponentActivity() {
    @Inject lateinit var privacy: PrivacyController
    private val model: AppViewModel by viewModels()
    private var lastWindowPolicy: PrivacyWindowPolicy? = null
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
        // A new instance is not a return to the one the user hid, even when the process survived.
        if (savedInstanceState == null) privacy.endSession()
        privacy.initialize()
        lifecycleScope.launch {
            privacy.state.collect {
                applyPrivacyPolicy()
            }
        }
        enableEdgeToEdge()
        if (savedInstanceState == null) { model.retainLink(intent.dataString); model.retainNotification(intent.getStringExtra(cc.neonteam.e1547.core.links.NOTIFICATION_ROUTE)) }
        setContent { App(model, privacy) }
    }
    override fun onStart() { super.onStart(); privacy.onForeground() }
    override fun onStop() {
        if (!isChangingConfigurations) { privacy.onBackground(); applyPrivacyPolicy() }
        super.onStop()
    }
    override fun onDestroy() {
        if (isFinishing && !isChangingConfigurations) privacy.endSession()
        super.onDestroy()
    }
    private fun applyPrivacyPolicy() {
        val policy = privacy.state.value.windowPolicy()
        if (lastWindowPolicy != policy) {
            AppLog.record(DiagnosticLevel.DEBUG, "privacy", "window.policy", mapOf(
                "sdk" to JsonPrimitive(android.os.Build.VERSION.SDK_INT), "secure" to JsonPrimitive(policy.secureWindow),
                "recentsSnapshot" to JsonPrimitive(policy.recentsScreenshotEnabled)))
            lastWindowPolicy = policy
        }
        if (policy.secureWindow) window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE) else window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
        if (android.os.Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(policy.recentsScreenshotEnabled)
    }
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        model.retainLink(intent.dataString)
        model.retainNotification(intent.getStringExtra(cc.neonteam.e1547.core.links.NOTIFICATION_ROUTE))
    }
}
