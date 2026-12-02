package cc.neonteam.e1547.about

import cc.neonteam.e1547.feature.about.DeveloperUnlock
import cc.neonteam.e1547.feature.about.NativeProductDestinations
import org.junit.Assert.*
import org.junit.Test

class AboutTest {
    @Test fun seventhTapUnlocksAndTwoSecondsOfInactivityRestartsSequence() {
        val unlock = DeveloperUnlock()
        repeat(6) { assertFalse(unlock.tap(it * 100L)) }
        assertTrue(unlock.tap(600))
        repeat(6) { assertFalse(unlock.tap(1_000 + it * 100L)) }
        assertFalse(unlock.tap(4_000))
        repeat(5) { assertFalse(unlock.tap(4_100 + it * 100L)) }
        assertTrue(unlock.tap(4_600))
    }
    @Test fun NativeReleaseAndSupportDestinationsStayUnset() {
        assertNull(NativeProductDestinations.releases); assertNull(NativeProductDestinations.support)
        assertNull(NativeProductDestinations.community); assertNull(NativeProductDestinations.donations)
        assertNull(NativeProductDestinations.donorFeed)
    }
}
