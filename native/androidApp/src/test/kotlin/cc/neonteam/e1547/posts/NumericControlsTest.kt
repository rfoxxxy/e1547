package cc.neonteam.e1547.posts

import cc.neonteam.e1547.core.media.videoSeekTarget
import cc.neonteam.e1547.feature.blacklist.NumberRange
import org.junit.Assert.*
import org.junit.Test

class NumericControlsTest {
    @Test fun rangeDraftPreservesStrictBoundsAndRejectsInvalidIntervals() {
        assertEquals(">20", NumberRange.canonical(">20"))
        assertEquals("<=-2", NumberRange.canonical("..-2"))
        assertEquals(">=20", NumberRange.canonical("=>20"))
        assertEquals("-10..-2", NumberRange.canonical("-10..-2"))
        assertNull(NumberRange.canonical("20..10"))
        assertNull(NumberRange.canonical("9223372036854775808"))
        assertNull(NumberRange.canonical(".."))
    }
    @Test fun repeatedSeeksClampAtBothEndsAndAllowUnknownDuration() {
        assertEquals(0L, videoSeekTarget(5_000, 30_000, -10_000))
        assertEquals(30_000L, videoSeekTarget(25_000, 30_000, 10_000))
        assertEquals(25_000L, videoSeekTarget(15_000, -1, 10_000))
        var position = 5_000L
        repeat(3) { position = videoSeekTarget(position, 60_000, 10_000) }
        assertEquals(35_000L, position)
    }
}
