package cc.neonteam.e1547.privacy

import cc.neonteam.e1547.core.privacy.PrivacyState
import cc.neonteam.e1547.core.privacy.PrivacyWindowPolicy
import cc.neonteam.e1547.core.privacy.windowPolicy
import org.junit.Assert.*
import org.junit.Test

class PrivacyWindowPolicyTest {
    private val unlocked = PrivacyState(loading = false, locked = false, storageLoaded = true)

    @Test fun configuredLockPermitsUnlockedScreenshotsOnEverySupportedApi() {
        for (state in listOf(unlocked.copy(hasPin = true), unlocked.copy(biometricEnabled = true),
            unlocked.copy(hasPin = true, biometricEnabled = true))) {
            assertFalse("Unlocked app lock must permit screenshots", state.windowPolicy().secureWindow)
            assertFalse(state.windowPolicy().recentsScreenshotEnabled)
        }
    }

    @Test fun secureDisplayProtectsUnlockedContentWithOrWithoutAppLock() {
        for (state in listOf(unlocked, unlocked.copy(hasPin = true), unlocked.copy(biometricEnabled = true))) {
            assertEquals(PrivacyWindowPolicy(true, false), state.copy(secureDisplay = true).windowPolicy())
        }
    }

    @Test fun loadingAndLockedContentRemainProtectedWithoutSecureDisplay() {
        for (state in listOf(PrivacyState(), unlocked.copy(loading = true), unlocked.copy(locked = true),
            unlocked.copy(locked = true, hasPin = true), unlocked.copy(locked = true, biometricEnabled = true))) {
            assertEquals(PrivacyWindowPolicy(true, false), state.windowPolicy())
        }
    }

    @Test fun hiddenUnlockedAppConcealsRecentsWithoutTheRecentsSwitchOnlyWhenLockIsConfigured() {
        val hidden = unlocked.copy(hidden = true)
        assertEquals(PrivacyWindowPolicy(true, false), hidden.copy(hasPin = true).windowPolicy(sdk = 32))
        assertEquals(PrivacyWindowPolicy(false, false), hidden.copy(hasPin = true).windowPolicy(sdk = 33))
        assertEquals(PrivacyWindowPolicy(false, true), hidden.windowPolicy(sdk = 32))
        assertEquals(PrivacyWindowPolicy(false, false), unlocked.copy(hasPin = true).windowPolicy(sdk = 32))
    }

    @Test fun removingLastLockRestoresRecentsSnapshots() {
        assertEquals(PrivacyWindowPolicy(false, true), unlocked.windowPolicy())
    }
}
