package cc.neonteam.e1547.posts

import cc.neonteam.e1547.ui.navigation.SwipeToClose
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SwipeToCloseTest {
    @Test fun onlyAGestureThatStartsAtTheTopOfAnUnzoomedPageMayDragIt() {
        assertTrue(SwipeToClose.eligible(enabled = true, atTop = true, zoomed = false, inSystemGestureArea = false))
        assertFalse("The setting turns it off", SwipeToClose.eligible(enabled = false, atTop = true, zoomed = false, inSystemGestureArea = false))
        assertFalse("A scrolled page scrolls instead", SwipeToClose.eligible(enabled = true, atTop = false, zoomed = false, inSystemGestureArea = false))
        assertFalse("A zoomed image pans instead", SwipeToClose.eligible(enabled = true, atTop = true, zoomed = true, inSystemGestureArea = false))
        assertFalse("The system's own edge gestures win", SwipeToClose.eligible(enabled = true, atTop = true, zoomed = false, inSystemGestureArea = true))
    }

    @Test fun aReleaseClosesPastTheDistanceOrWithAFlingTheSameWay() {
        assertFalse(SwipeToClose.closes(offset = 0f, velocity = 5000f))
        assertFalse(SwipeToClose.closes(offset = 120f, velocity = 0f))
        assertTrue(SwipeToClose.closes(offset = 121f, velocity = 0f))
        assertTrue("A fast fling closes early", SwipeToClose.closes(offset = 20f, velocity = 701f))
        assertFalse(SwipeToClose.closes(offset = 20f, velocity = 700f))
        assertFalse("A fling back towards the start settles", SwipeToClose.closes(offset = 60f, velocity = -2000f))
        assertTrue("Fullscreen may close upwards", SwipeToClose.closes(offset = -130f, velocity = 0f))
        assertTrue(SwipeToClose.closes(offset = -30f, velocity = -900f))
    }

    @Test fun theDragFollowsTheFingerAndShrinksTheContent() {
        assertEquals(0f, SwipeToClose.progress(0f), 0f)
        assertEquals(0.5f, SwipeToClose.progress(120f), 0.0001f)
        assertEquals(1f, SwipeToClose.progress(-480f), 0f)
        assertEquals(1f, SwipeToClose.scale(0f), 0f)
        assertEquals(0.86f, SwipeToClose.scale(120f), 0.0001f)
        assertEquals(0.72f, SwipeToClose.scale(1000f), 0.0001f)
        assertEquals("Chrome fades twice as fast", 0f, SwipeToClose.chromeAlpha(120f), 0.0001f)
        assertEquals(0.5f, SwipeToClose.chromeAlpha(60f), 0.0001f)
        assertEquals("The back gesture's progress is the drag over the full travel", 0.25f, SwipeToClose.seek(250f), 0.0001f)
        assertEquals(1f, SwipeToClose.seek(5000f), 0f)
        assertEquals(0f, SwipeToClose.seek(-10f), 0f)
    }
}
