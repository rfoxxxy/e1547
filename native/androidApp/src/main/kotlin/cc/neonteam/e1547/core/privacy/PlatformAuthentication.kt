package cc.neonteam.e1547.core.privacy

import android.app.Activity
import android.content.Context
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.CancellationSignal
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine

interface PrivacyAuthenticator {
    fun available(): Boolean
    suspend fun authenticate(activity: Activity?, title: String)
    fun cancel()
}

class PlatformAuthentication(private val context: Context) : PrivacyAuthenticator {
    private var cancellation: CancellationSignal? = null
    private val authenticators = BiometricManager.Authenticators.BIOMETRIC_STRONG or BiometricManager.Authenticators.DEVICE_CREDENTIAL
    override fun available(): Boolean = runCatching {
        context.getSystemService(BiometricManager::class.java).canAuthenticate(authenticators) == BiometricManager.BIOMETRIC_SUCCESS
    }.getOrDefault(false)

    override suspend fun authenticate(activity: Activity?, title: String) {
        if (activity == null || !available()) throw PrivacyException(PrivacyError.UNAVAILABLE)
        cancel()
        val signal = CancellationSignal(); cancellation = signal
        try {
            suspendCancellableCoroutine { continuation ->
                val completed = AtomicBoolean(false)
                continuation.invokeOnCancellation { signal.cancel() }
                val prompt = BiometricPrompt.Builder(activity).setTitle(title).setAllowedAuthenticators(authenticators).build()
                prompt.authenticate(signal, activity.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                        if (completed.compareAndSet(false, true)) continuation.resume(Unit)
                    }
                    override fun onAuthenticationError(code: Int, message: CharSequence) {
                        val error = if (code == BiometricPrompt.BIOMETRIC_ERROR_CANCELED || code == BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED)
                            PrivacyError.CANCELLED else PrivacyError.AUTHENTICATION
                        if (completed.compareAndSet(false, true)) continuation.resumeWithException(PrivacyException(error))
                    }
                    // Nonterminal failed recognition stays inside the system prompt.
                    override fun onAuthenticationFailed() = Unit
                })
            }
        } finally { if (cancellation === signal) cancellation = null }
    }
    override fun cancel() { cancellation?.cancel(); cancellation = null }
}
