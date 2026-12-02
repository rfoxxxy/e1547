package cc.neonteam.e1547.privacy

import android.app.Activity
import android.content.Intent
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry
import androidx.test.runner.lifecycle.Stage
import cc.neonteam.e1547.MainActivity
import cc.neonteam.e1547.core.privacy.PrivacyController
import cc.neonteam.e1547.probe.MediaProbeActivity
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.junit.Assert.*
import org.junit.Assume.assumeFalse
import org.junit.Test

/**
 * The relock grace belongs to the task the user hid: a finished activity, or a new instance of it,
 * starts locked like a cold start even while the process lives on (for example for a running download).
 */
class PrivacySessionTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()

    @Test fun onlyTheHiddenActivityKeepsItsUnlockedSession() = runBlocking {
        val first = ActivityScenario.launch(MainActivity::class.java)
        lateinit var privacy: PrivacyController
        first.onActivity { privacy = it.privacy }
        withTimeout(10_000) { privacy.state.first { it.storageLoaded } }
        if (privacy.state.value.hasPin) {
            // Only this test's own PIN, left by an interrupted run, is cleared; any other PIN skips the test.
            main { privacy.unlock(PIN) }
            withTimeout(UNLOCK_MS) { privacy.state.first { !it.authenticating } }
            if (privacy.unlocked) main { privacy.removePin() } else first.close()
        }
        assumeFalse("The device's own PIN is never touched", privacy.state.value.hasPin)
        var closed = false
        var primary: Throwable? = null
        try {
            main { privacy.setPin(PIN, PIN) }
            unlock(privacy)

            first.recreate()
            assertTrue("A configuration change keeps the session", privacy.unlocked)
            first.moveToState(Lifecycle.State.CREATED); first.moveToState(Lifecycle.State.RESUMED)
            assertTrue("Returning to the hidden activity keeps the session", privacy.unlocked)

            // A second instance (here opened from another screen above the first, as a link from another app
            // would be) is a new UI, not a return to the hidden one. ActivityScenario would clear the task, so start it by hand.
            first.onActivity { it.startActivity(Intent(it, MediaProbeActivity::class.java)) }
            val other = awaitResumed { it is MediaProbeActivity }
            instrumentation.runOnMainSync { other.startActivity(Intent(other, MainActivity::class.java)) }
            val second = awaitResumed { it is MainActivity }
            assertEquals("The hidden instance lives on beside the new one", Lifecycle.State.CREATED, first.state)
            assertFalse("A new activity instance starts locked", privacy.unlocked)
            // One at a time: the instances share one foreground flag, so the new one must stop before the first starts.
            instrumentation.runOnMainSync { second.finish() }; awaitStage(second, Stage.DESTROYED)
            instrumentation.runOnMainSync { other.finish() }; awaitStage(other, Stage.DESTROYED)
            first.moveToState(Lifecycle.State.RESUMED)
            unlock(privacy)

            first.close(); closed = true
            assertFalse("A finished activity ends the session", privacy.unlocked)
            ActivityScenario.launch(MainActivity::class.java).use {
                assertFalse("Reopening within the grace still asks for the PIN", privacy.unlocked)
            }
        } catch (failure: Throwable) {
            primary = failure; throw failure
        } finally {
            try {
                if (!closed) runCatching { first.close() }
                ActivityScenario.launch(MainActivity::class.java).use {
                    // A failed run can leave a stopped instance whose late onStop marked the app hidden.
                    main { privacy.onForeground() }
                    if (privacy.state.value.hasPin) { unlock(privacy); main { privacy.removePin() } }
                }
                assertFalse(privacy.state.value.hasPin)
            } catch (cleanup: Throwable) { primary?.addSuppressed(cleanup) ?: throw cleanup }
        }
    }

    private suspend fun unlock(privacy: PrivacyController) {
        main { privacy.unlock(PIN) }
        withTimeout(UNLOCK_MS) { privacy.state.first { !it.locked && !it.authenticating } }
    }
    private suspend fun <T> main(block: suspend () -> T): T = withContext(Dispatchers.Main) { block() }
    private fun awaitStage(activity: Activity, stage: Stage) {
        val deadline = System.currentTimeMillis() + 10_000
        while (System.currentTimeMillis() < deadline) {
            var current: Stage? = null
            // A collected activity is no longer known to the monitor; it is gone either way.
            instrumentation.runOnMainSync { current = runCatching { ActivityLifecycleMonitorRegistry.getInstance().getLifecycleStageOf(activity) }.getOrDefault(Stage.DESTROYED) }
            if (current == stage) { instrumentation.waitForIdleSync(); return }
            Thread.sleep(50)
        }
        fail("The activity never reached $stage")
    }
    private fun awaitResumed(match: (Activity) -> Boolean): Activity {
        val deadline = System.currentTimeMillis() + 10_000
        while (System.currentTimeMillis() < deadline) {
            var found: Activity? = null
            instrumentation.runOnMainSync { found = ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED).firstOrNull(match) }
            found?.let { instrumentation.waitForIdleSync(); return it }
            Thread.sleep(50)
        }
        fail("The activity never resumed"); throw IllegalStateException()
    }
    private companion object {
        const val PIN = "2468"
        /** The PIN verifier is deliberately slow; on an emulator one check takes several seconds. */
        const val UNLOCK_MS = 60_000L
    }
}
