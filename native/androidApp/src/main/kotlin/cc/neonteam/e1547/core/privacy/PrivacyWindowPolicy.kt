package cc.neonteam.e1547.core.privacy

import android.os.Build

data class PrivacyWindowPolicy(val secureWindow: Boolean, val recentsScreenshotEnabled: Boolean)

/** Apply proactively from Activity, before any thumbnail capture or Compose update. */
fun PrivacyState.windowPolicy(sdk: Int = Build.VERSION.SDK_INT): PrivacyWindowPolicy {
    val lockConfigured = hasPin || biometricEnabled
    val protectRecents = loading || locked || lockConfigured || secureDisplay
    // App lock and Secure display are independent, including on platforms
    // without a recents-only screenshot switch. A PIN must not block unlocked screenshots.
    // Before API 33 only FLAG_SECURE keeps an unlocked, hidden session out of the recents thumbnail.
    val concealHidden = hidden && lockConfigured && sdk < 33
    return PrivacyWindowPolicy(
        secureWindow = loading || locked || secureDisplay || concealHidden,
        recentsScreenshotEnabled = !protectRecents,
    )
}
