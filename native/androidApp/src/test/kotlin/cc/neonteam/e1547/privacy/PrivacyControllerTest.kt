package cc.neonteam.e1547.privacy

import android.app.Activity
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.emptyPreferences
import cc.neonteam.e1547.core.privacy.*
import cc.neonteam.e1547.core.storage.GlobalPreferences
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.coroutines.Continuation
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.coroutines.suspendCoroutine
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test
import cc.neonteam.e1547.core.privacy.PrivacyController.Companion.RELOCK_AFTER_MS

class PrivacyControllerTest {
    @Test fun verifierUsesSaltAndExactUnicodeWithoutRawPersistenceOrLengthLimit() {
        val pin = "１２3\u0000🐾" + "7".repeat(100)
        val first = PinVerifier.create(pin); val second = PinVerifier.create(pin)
        assertTrue(first.valid()); assertNotEquals(first.salt, second.salt)
        assertTrue(first.verifies(pin)); assertFalse(first.verifies("123\u0000🐾" + "7".repeat(100)))
        assertFalse(Json.encodeToString(first).contains("🐾")); assertEquals("PinVerifier(redacted)", first.toString())
        assertFalse(first.copy(iterations = 1).valid())
        try { PinVerifier.create(""); fail("Empty PIN accepted") } catch (error: PrivacyException) { assertEquals(PrivacyError.EMPTY_PIN, error.reason) }
    }

    @Test fun startupAndFailedStorageGateSynchronouslyBeforeAnyNavigation() = runBlocking {
        val storage = MemoryPolicy(PrivacyPolicy(pin = PinVerifier.create("1234")))
        val controller = controller(storage)
        try {
            assertFalse(controller.unlocked)
            controller.initialize(); controller.loaded()
            assertFalse(controller.unlocked); assertTrue(controller.state.value.hasPin)
            controller.unlock("wrong"); controller.finishedAuthentication()
            assertFalse(controller.unlocked); assertEquals(PrivacyError.INCORRECT_PIN, controller.state.value.error)
            controller.unlock("1234"); controller.finishedAuthentication(); assertTrue(controller.unlocked)
            hide(controller, RELOCK_AFTER_MS); assertFalse(controller.unlocked)
        } finally { controller.close() }
        storage.failRead = true
        val broken = controller(storage)
        try {
            broken.initialize(); broken.loaded()
            assertFalse(broken.unlocked); assertFalse(broken.state.value.storageLoaded)
            broken.onBackground(); assertEquals(PrivacyError.STORAGE, broken.state.value.error)
            storage.failRead = false; broken.initialize(); broken.loaded()
            assertTrue(broken.state.value.hasPin); assertFalse(broken.unlocked)
        } finally { broken.close() }
    }

    @Test fun confirmationAndCancelledHashPreserveOldPolicyWhileSuccessfulWritesRelock() = runBlocking {
        val storage = MemoryPolicy(); val events = mutableListOf<String>()
        val controller = controller(storage, events = events)
        try {
            controller.initialize(); controller.loaded(); assertTrue(controller.unlocked)
            try { controller.setPin("one", "two"); fail("Mismatch accepted") } catch (failure: PrivacyException) { assertEquals(PrivacyError.PIN_MISMATCH, failure.reason) }
            assertEquals(0, storage.writes)
            val cancelled = launch(start = CoroutineStart.UNDISPATCHED) { controller.setPin("FirstSecret", "FirstSecret") }
            cancelled.cancelAndJoin()
            assertEquals(0, storage.writes); assertFalse(storage.value.enabled); assertTrue(controller.unlocked)
            controller.setPin("SecondSecret", "SecondSecret")
            assertTrue(storage.value.pin?.verifies("SecondSecret") == true)
            assertFalse(controller.unlocked); assertFalse(events.joinToString().contains("SecondSecret"))
            controller.unlock("SecondSecret"); controller.finishedAuthentication(); controller.removePin()
            assertTrue(controller.unlocked); assertNull(storage.value.pin)
        } finally { controller.close() }
    }

    @Test fun biometricPolicySurvivesEmptyPreferencesAndLateCallbacksCannotUnlockAfterBackground() = runBlocking {
        val authentication = ManualAuthentication()
        val storage = MemoryPolicy(PrivacyPolicy(biometricEnabled = true))
        val controller = controller(storage, authentication)
        try {
            controller.initialize(); controller.loaded()
            assertTrue(controller.state.value.biometricEnabled); assertFalse(controller.unlocked)
            controller.unlockWithBiometrics(null, "test"); authentication.waitForRequest()
            controller.onForeground() // Returning from the prompt does not invalidate the attempt.
            authentication.complete(); controller.finishedAuthentication(); assertTrue(controller.unlocked)
            hide(controller, RELOCK_AFTER_MS)
            controller.unlockWithBiometrics(null, "test"); authentication.waitForRequest()
            controller.onBackground(); assertFalse(controller.unlocked)
            authentication.complete(); yield(); assertFalse(controller.unlocked)
            controller.onForeground(); controller.unlockWithBiometrics(null, "test"); authentication.waitForRequest()
            authentication.reject(PrivacyError.CANCELLED); controller.finishedAuthentication()
            assertFalse(controller.unlocked); assertEquals(PrivacyError.CANCELLED, controller.state.value.error)
        } finally { controller.close() }
    }

    @Test fun unlockedAppRelocksOnlyAfterBeingHiddenForAnHour() = runBlocking {
        val storage = MemoryPolicy(PrivacyPolicy(pin = PinVerifier.create("1234")))
        val controller = controller(storage)
        try {
            controller.initialize(); controller.loaded()
            controller.unlock("1234"); controller.finishedAuthentication(); assertTrue(controller.unlocked)
            controller.onBackground(); assertTrue("Hiding alone keeps the session", controller.unlocked)
            assertTrue("Recents stay concealed while hidden", controller.state.value.hidden)
            clock += RELOCK_AFTER_MS - 1; controller.onForeground(); assertTrue(controller.unlocked)
            assertFalse(controller.state.value.hidden)
            hide(controller, RELOCK_AFTER_MS - 1); hide(controller, RELOCK_AFTER_MS - 1)
            assertTrue("Each hide measures its own absence", controller.unlocked)
            hide(controller, RELOCK_AFTER_MS); assertFalse(controller.unlocked)
            controller.onBackground(); controller.onForeground(); assertFalse("A locked app stays locked", controller.unlocked)
        } finally { controller.close() }
    }

    @Test fun anEndedSessionRelocksAndCarriesNoGraceIntoTheNextUi() = runBlocking {
        val storage = MemoryPolicy(PrivacyPolicy(pin = PinVerifier.create("1234")))
        val controller = controller(storage)
        try {
            controller.initialize(); controller.loaded()
            controller.unlock("1234"); controller.finishedAuthentication(); assertTrue(controller.unlocked)
            controller.onBackground(); controller.endSession()
            clock += 1; controller.onForeground()
            assertFalse("A new UI after the old one finished starts locked", controller.unlocked)
            controller.unlock("1234"); controller.finishedAuthentication(); assertTrue(controller.unlocked)
            controller.endSession(); assertFalse("Ending a visible session locks it too", controller.unlocked)
            controller.unlock("1234"); controller.finishedAuthentication()
            hide(controller, RELOCK_AFTER_MS - 1); assertTrue("The next session gets its own grace", controller.unlocked)
        } finally { controller.close() }
        val open = controller(MemoryPolicy())
        try {
            open.initialize(); open.loaded(); open.endSession()
            assertTrue("Without a lock policy nothing locks", open.unlocked)
        } finally { open.close() }
    }

    @Test fun unavailableOrFailedBiometricsNeverDisableAnExistingPolicy() = runBlocking {
        val authentication = ManualAuthentication().apply { enabled = false }
        val storage = MemoryPolicy()
        val controller = controller(storage, authentication)
        try {
            controller.initialize(); controller.loaded()
            try { controller.setBiometricEnabled(true); fail("Unavailable method enabled") } catch (error: PrivacyException) { assertEquals(PrivacyError.UNAVAILABLE, error.reason) }
            assertFalse(storage.value.biometricEnabled)
            authentication.enabled = true; controller.onForeground(); controller.setBiometricEnabled(true)
            assertFalse(controller.unlocked); assertTrue(storage.value.biometricEnabled)
            controller.unlockWithBiometrics(null, "test"); authentication.waitForRequest()
            authentication.reject(PrivacyError.AUTHENTICATION); controller.finishedAuthentication()
            assertFalse(controller.unlocked); assertTrue(storage.value.biometricEnabled)
        } finally { controller.close() }
    }

    @Test fun failedWriteFailsClosedAndRetryReadsCommittedPolicy() = runBlocking {
        val storage = MemoryPolicy(); val controller = controller(storage)
        try {
            controller.initialize(); controller.loaded(); storage.failWrite = true
            try { controller.setBiometricEnabled(true); fail("Failed write accepted") } catch (error: PrivacyException) { assertEquals(PrivacyError.STORAGE, error.reason) }
            assertFalse(controller.unlocked); assertFalse(controller.state.value.storageLoaded); assertFalse(storage.value.biometricEnabled)
            storage.failWrite = false; controller.initialize(); controller.loaded(); assertTrue(controller.unlocked)
        } finally { controller.close() }
    }

    @Test fun committedWritePublishesLockedStateEvenWhenCallerIsCancelledDuringIo() = runBlocking {
        val entered = CountDownLatch(1); val release = CountDownLatch(1)
        val storage = MemoryPolicy().apply { beforeWrite = { entered.countDown(); check(release.await(5, TimeUnit.SECONDS)) } }
        val controller = controller(storage)
        try {
            controller.initialize(); controller.loaded()
            val saving = launch { controller.setBiometricEnabled(true) }
            withContext(Dispatchers.IO) { assertTrue(entered.await(5, TimeUnit.SECONDS)) }
            saving.cancel(); controller.onBackground(); release.countDown(); saving.join()
            assertTrue(storage.value.biometricEnabled); assertTrue(controller.state.value.biometricEnabled)
            assertFalse(controller.unlocked)
        } finally { release.countDown(); controller.close() }
    }

    private var clock = 0L
    private fun hide(controller: PrivacyController, forMillis: Long) { controller.onBackground(); clock += forMillis; controller.onForeground() }
    private fun controller(storage: MemoryPolicy, authentication: ManualAuthentication = ManualAuthentication(), events: MutableList<String> = mutableListOf()) =
        PrivacyController(storage, authentication, GlobalPreferences(MemoryPreferences()), Dispatchers.Unconfined, Dispatchers.IO, Dispatchers.Default, { events.add(it) }, { clock })
    private suspend fun PrivacyController.loaded() = withTimeout(5_000) { state.first { !it.loading } }
    private suspend fun PrivacyController.finishedAuthentication() = withTimeout(5_000) { state.first { !it.authenticating } }
}

private class MemoryPolicy(@Volatile var value: PrivacyPolicy = PrivacyPolicy()) : PrivacyPolicyStorage {
    @Volatile var failRead = false
    @Volatile var failWrite = false
    @Volatile var writes = 0
    var beforeWrite: (() -> Unit)? = null
    override fun read(): PrivacyPolicy { if (failRead) throw PrivacyException(PrivacyError.STORAGE); return value }
    override fun write(policy: PrivacyPolicy) {
        beforeWrite?.invoke()
        if (failWrite) throw PrivacyException(PrivacyError.STORAGE)
        writes++; value = policy
    }
}
private class MemoryPreferences : DataStore<Preferences> {
    private val values = MutableStateFlow(emptyPreferences())
    override val data: Flow<Preferences> = values
    override suspend fun updateData(transform: suspend (t: Preferences) -> Preferences): Preferences = transform(values.value).also { values.value = it }
}
private class ManualAuthentication : PrivacyAuthenticator {
    var enabled = true
    private var pending: Continuation<Unit>? = null
    override fun available() = enabled
    override suspend fun authenticate(activity: Activity?, title: String) = suspendCoroutine<Unit> { pending = it }
    override fun cancel() {} // Deliberately allow a terminal callback after cancellation.
    suspend fun waitForRequest() = withTimeout(5_000) { while (pending == null) yield() }
    fun complete() { val value = requireNotNull(pending); pending = null; value.resume(Unit) }
    fun reject(reason: PrivacyError) { val value = requireNotNull(pending); pending = null; value.resumeWithException(PrivacyException(reason)) }
}
