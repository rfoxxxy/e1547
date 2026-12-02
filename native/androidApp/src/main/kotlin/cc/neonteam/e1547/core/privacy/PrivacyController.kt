package cc.neonteam.e1547.core.privacy

import android.app.Activity
import android.content.Context
import android.os.SystemClock
import cc.neonteam.e1547.core.logs.AppLog
import cc.neonteam.e1547.core.logs.DiagnosticLevel
import cc.neonteam.e1547.core.storage.GlobalPreferences
import dagger.hilt.android.qualifiers.ApplicationContext
import java.io.File
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

data class PrivacyState(
    val loading: Boolean = true, val locked: Boolean = true, val hasPin: Boolean = false,
    val biometricEnabled: Boolean = false, val biometricAvailable: Boolean = false,
    val authenticating: Boolean = false, val saving: Boolean = false,
    val secureDisplay: Boolean = false, val incognitoKeyboard: Boolean = false,
    val error: PrivacyError? = null, val cycle: Long = 0, val storageLoaded: Boolean = false,
    /** The app is in the background; drives recents concealment where no recents-only switch exists. */
    val hidden: Boolean = false,
)

/** Main-thread lifecycle/auth boundary; policy reads, crypto and writes run off main. */
@Singleton class PrivacyController internal constructor(
    private val storage: PrivacyPolicyStorage,
    private val authenticator: PrivacyAuthenticator,
    private val preferences: GlobalPreferences,
    dispatcher: CoroutineDispatcher,
    private val ioDispatcher: CoroutineDispatcher,
    private val cryptoDispatcher: CoroutineDispatcher,
    private val log: (String) -> Unit,
    /** Monotonic time that keeps counting during device sleep. */
    private val now: () -> Long,
) {
    @Inject constructor(@ApplicationContext context: Context, preferences: GlobalPreferences) : this(
        EncryptedPrivacyStorage(File(context.applicationInfo.dataDir, "no_backup/privacy/policy.bin"), "${context.packageName}.privacy.v1"),
        PlatformAuthentication(context), preferences, Dispatchers.Main.immediate, Dispatchers.IO, Dispatchers.Default,
        { event -> AppLog.record(DiagnosticLevel.INFO, "privacy", event) }, SystemClock::elapsedRealtime,
    )
    private val scope = CoroutineScope(SupervisorJob() + dispatcher)
    private val mutation = Mutex()
    private val mutableState = MutableStateFlow(PrivacyState())
    val state = mutableState.asStateFlow()
    val unlocked: Boolean get() = mutableState.value.let { !it.loading && !it.locked }
    private var policy: PrivacyPolicy? = null
    private var loaded = false
    private var generation = 0L
    private var foreground = true
    private var hiddenAt: Long? = null
    private var loadJob: Job? = null
    private var authentication: Job? = null
    private var preferenceJob: Job? = null

    fun initialize() {
        // A failed load publishes its error before its job completes; a retry in that window must still run.
        if (loaded || loadJob?.isActive == true && mutableState.value.loading) return
        cancelAuthentication()
        mutableState.update { it.copy(loading = true, locked = true, error = null) }
        loadJob = scope.launch {
            try {
                val settings = preferences.settings.first()
                val value = mutation.withLock { withContext(ioDispatcher) { storage.read().also(PrivacyPolicy::validate) } }
                policy = value; loaded = true
                mutableState.update { it.copy(loading = false, locked = value.enabled, hasPin = value.pin != null,
                    biometricEnabled = value.biometricEnabled, biometricAvailable = authenticator.available(),
                    secureDisplay = settings.secureDisplay, incognitoKeyboard = settings.incognitoKeyboard, error = null, storageLoaded = true) }
                observePreferences()
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                loaded = false; mutableState.update { it.copy(loading = false, locked = true, error = PrivacyError.STORAGE, storageLoaded = false) }
            }
        }
    }

    /** Call for actual app backgrounding, never merely onPause/window focus loss. */
    fun onBackground() {
        foreground = false
        mutableState.update { it.copy(hidden = true) }
        // A locked gate restarts its cycle; an unlocked session only relocks after a long absence.
        if (unlocked) { if (hiddenAt == null) hiddenAt = now() } else lock()
    }
    fun onForeground() {
        foreground = true
        val since = hiddenAt; hiddenAt = null
        mutableState.update { it.copy(hidden = false, biometricAvailable = authenticator.available()) }
        if (since != null && now() - since >= RELOCK_AFTER_MS) lock()
    }
    /**
     * The activity that held the session finished, or a new one started without saved state: drop the
     * relock grace and lock now, as a cold start would. The grace covers only returning to the hidden UI;
     * the process can outlive it (a running download keeps it alive after the task is swiped away).
     */
    fun endSession() {
        // Before the policy loads the gate is already closed and the load decides it; this only skips a spurious lock log.
        if (loaded) lock()
    }
    fun lock() {
        cancelAuthentication()
        mutableState.update { it.copy(locked = !loaded || policy?.enabled != false, authenticating = false,
            saving = false, error = if (!loaded && !it.loading) PrivacyError.STORAGE else null, cycle = it.cycle + 1) }
        if (mutableState.value.locked) log("lock.locked")
    }
    fun cancelAuthentication() {
        generation++
        authenticator.cancel(); authentication?.cancel(); authentication = null
        mutableState.update { it.copy(authenticating = false) }
    }
    fun unlock(pin: String) {
        val credential = policy?.pin ?: return
        if (!loaded || !foreground || !state.value.locked || state.value.authenticating) return
        val token = generation
        mutableState.update { it.copy(authenticating = true, error = null) }
        authentication = scope.launch {
            try {
                val accepted = withContext(cryptoDispatcher) { credential.verifies(pin) }
                ensureActive()
                if (token != generation || !foreground) return@launch
                if (accepted) { mutableState.update { it.copy(locked = false, error = null) }; log("lock.unlocked.pin") }
                else { mutableState.update { it.copy(error = PrivacyError.INCORRECT_PIN) }; log("lock.rejected.pin") }
            } catch (error: Exception) {
                if (token == generation) mutableState.update { it.copy(error = if (error is CancellationException) PrivacyError.CANCELLED else PrivacyError.STORAGE) }
            } finally { if (token == generation) mutableState.update { it.copy(authenticating = false) } }
        }
    }
    fun unlockWithBiometrics(activity: Activity?, title: String) {
        if (!loaded || !foreground || policy?.biometricEnabled != true || !state.value.locked || state.value.authenticating) return
        val token = generation
        mutableState.update { it.copy(authenticating = true, error = null) }
        authentication = scope.launch {
            try {
                authenticator.authenticate(activity, title)
                ensureActive()
                if (token != generation || !foreground || policy?.biometricEnabled != true) return@launch
                mutableState.update { it.copy(locked = false, error = null) }; log("lock.unlocked.device")
            } catch (error: Exception) {
                if (token == generation) {
                    val reason = (error as? PrivacyException)?.reason ?: if (error is CancellationException) PrivacyError.CANCELLED else PrivacyError.AUTHENTICATION
                    mutableState.update { it.copy(error = reason) }; log("lock.rejected.device")
                }
            } finally { if (token == generation) mutableState.update { it.copy(authenticating = false) } }
        }
    }

    suspend fun setPin(pin: String, confirmation: String) {
        requireUnlocked()
        if (pin.isEmpty()) throw PrivacyException(PrivacyError.EMPTY_PIN)
        if (pin != confirmation) throw PrivacyException(PrivacyError.PIN_MISMATCH)
        val token = generation
        mutableState.update { it.copy(saving = true, error = null) }
        try {
            val verifier = withContext(cryptoDispatcher) { PinVerifier.create(pin) }
            currentCoroutineContext().ensureActive()
            if (token != generation || !unlocked) throw CancellationException()
            commit(requireNotNull(policy).copy(pin = verifier))
            log("lock.pin.changed")
        } finally { if (token == generation) mutableState.update { it.copy(saving = false) } }
    }
    suspend fun removePin() { requireUnlocked(); commit(requireNotNull(policy).copy(pin = null)); log("lock.pin.removed") }
    suspend fun setBiometricEnabled(enabled: Boolean) {
        requireUnlocked()
        if (enabled && !authenticator.available()) throw PrivacyException(PrivacyError.UNAVAILABLE)
        commit(requireNotNull(policy).copy(biometricEnabled = enabled)); log("lock.biometry.changed")
    }

    private fun requireUnlocked() {
        if (!loaded || !unlocked || state.value.saving) throw PrivacyException(PrivacyError.AUTHENTICATION)
    }
    private suspend fun commit(value: PrivacyPolicy) {
        currentCoroutineContext().ensureActive()
        mutableState.update { it.copy(saving = true) }
        // Once a confirmed write starts, finish the atomic storage transaction
        // and publish its policy even if the UI disappears. Cancellation must not
        // leave disk locked while this process still believes locking is disabled.
        withContext(NonCancellable) {
            try {
                mutation.withLock { withContext(ioDispatcher) { storage.write(value) } }
                cancelAuthentication(); policy = value; loaded = true
                mutableState.update { it.copy(loading = false, locked = value.enabled, hasPin = value.pin != null,
                    biometricEnabled = value.biometricEnabled, saving = false, error = null, cycle = it.cycle + 1, storageLoaded = true) }
            } catch (error: Exception) {
                loaded = false; cancelAuthentication()
                mutableState.update { it.copy(loading = false, locked = true, saving = false, error = PrivacyError.STORAGE, storageLoaded = false) }
                throw PrivacyException(PrivacyError.STORAGE)
            }
        }
    }
    fun secureDisplay(value: Boolean) = savePreference { preferences.secureDisplay(value) }
    fun incognitoKeyboard(value: Boolean) = savePreference { preferences.incognitoKeyboard(value) }
    private fun savePreference(write: suspend () -> Unit) {
        if (!unlocked) return
        scope.launch {
            try { write(); mutableState.update { it.copy(error = null) } }
            catch (error: Exception) { if (error is CancellationException) throw error; mutableState.update { it.copy(error = PrivacyError.PREFERENCES) } }
        }
    }
    private fun observePreferences() {
        if (preferenceJob?.isActive == true) return
        preferenceJob = scope.launch {
            try { preferences.settings.collect { settings ->
                mutableState.update { it.copy(secureDisplay = settings.secureDisplay, incognitoKeyboard = settings.incognitoKeyboard) }
            } } catch (error: Exception) { if (error is CancellationException) throw error; mutableState.update { it.copy(error = PrivacyError.PREFERENCES) } }
        }
    }
    internal fun close() { cancelAuthentication(); scope.cancel() }

    companion object {
        /** Matches the reference app: an unlocked session survives shorter absences. */
        const val RELOCK_AFTER_MS = 60 * 60 * 1000L
    }
}
