package cc.neonteam.e1547.feature.identity

import android.annotation.SuppressLint
import android.net.Uri
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.ChallengeTarget
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.api.APP_USER_AGENT
import cc.neonteam.e1547.ui.navigation.AppIcon
import cc.neonteam.e1547.ui.navigation.FullscreenDialog
import kotlin.coroutines.resume
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

private val browserCookies = Mutex()
private suspend fun clearBrowserCookies() = suspendCancellableCoroutine { continuation ->
    CookieManager.getInstance().removeAllCookies { if (continuation.isActive) continuation.resume(Unit) }
}

/** The sole in-app WebView cookie jar is leased, emptied before use and erased on every exit. */
@SuppressLint("SetJavaScriptEnabled")
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChallengeScreen(target: ChallengeTarget, onDismiss: () -> Unit, onComplete: (String?) -> Unit) {
    var ready by remember(target) { mutableStateOf(false) }
    LaunchedEffect(target) {
        browserCookies.withLock {
            try {
                clearBrowserCookies()
                WebStorage.getInstance().deleteAllData()
                val manager = CookieManager.getInstance()
                manager.setAcceptCookie(true)
                target.cookie?.split(';')?.forEach { cookie ->
                    suspendCancellableCoroutine { continuation ->
                        manager.setCookie(target.host, "${cookie.trim()}; Path=/" + if (target.host.startsWith("https:")) "; Secure" else "") {
                            if (continuation.isActive) continuation.resume(Unit)
                        }
                    }
                }
                ready = true
                awaitCancellation()
            } finally {
                ready = false
                withContext(NonCancellable) {
                    clearBrowserCookies()
                    WebStorage.getInstance().deleteAllData()
                    CookieManager.getInstance().flush()
                }
            }
        }
    }
    FullscreenDialog(onDismissRequest = onDismiss) {
        Scaffold(topBar = {
            TopAppBar(title = { Text(stringResource(R.string.challenge_title)) }, navigationIcon = {
                IconButton(onClick = onDismiss) { AppIcon(R.drawable.ic_back, stringResource(R.string.action_close)) }
            })
        }, bottomBar = {
            Surface {
                Button(enabled = ready, onClick = { onComplete(CookieManager.getInstance().getCookie(target.host)) },
                    modifier = Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 20.dp, vertical = 12.dp).heightIn(min = 56.dp),
                    shape = MaterialTheme.shapes.extraLarge) {
                    Text(stringResource(R.string.action_done), style = MaterialTheme.typography.titleMedium)
                }
            }
        }) { padding ->
            Column(Modifier.fillMaxSize().padding(padding)) {
                Text(stringResource(R.string.challenge_description), modifier = Modifier.padding(16.dp))
                if (!ready) LinearProgressIndicator(Modifier.fillMaxWidth())
                else AndroidView(factory = { context ->
                    WebView(context).apply {
                        settings.javaScriptEnabled = true
                        settings.domStorageEnabled = true
                        settings.allowFileAccess = false
                        settings.allowContentAccess = false
                        settings.userAgentString = target.userAgent
                        CookieManager.getInstance().setAcceptThirdPartyCookies(this, false)
                        webViewClient = object : WebViewClient() {
                            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                                val original = Uri.parse(target.host)
                                fun effectivePort(uri: Uri) = if (uri.port != -1) uri.port else if (uri.scheme == "https") 443 else 80
                                return request.url.scheme != original.scheme || request.url.host != original.host || effectivePort(request.url) != effectivePort(original)
                            }
                        }
                        loadUrl(target.host)
                    }
                }, onRelease = { view -> view.stopLoading(); view.clearHistory(); view.clearCache(true); view.destroy() }, modifier = Modifier.fillMaxSize().testTag("challenge_browser"))
            }
        }
    }
}
