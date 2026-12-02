package cc.neonteam.e1547.posts

import cc.neonteam.e1547.feature.posts.RefreshNote
import org.junit.Assert.*
import org.junit.Test

class RefreshNoteTest {
    @Test fun aRefreshThatFailsSaysSo() {
        assertEquals(RefreshNote.FAILED, RefreshNote.after(before = listOf(1, 2), after = listOf(1, 2), failed = true))
        assertEquals(RefreshNote.FAILED, RefreshNote.after(before = null, after = null, failed = true))
    }

    @Test fun anUnchangedFirstPageIsUpToDate() {
        assertEquals(RefreshNote.UP_TO_DATE, RefreshNote.after(before = listOf(3, 2, 1), after = listOf(3, 2, 1), failed = false))
        assertEquals(RefreshNote.UP_TO_DATE, RefreshNote.after(before = emptyList(), after = emptyList(), failed = false))
    }

    @Test fun newOrReorderedPostsOrAnUnknownStartNeedNoNote() {
        assertNull(RefreshNote.after(before = listOf(3, 2, 1), after = listOf(4, 3, 2, 1), failed = false))
        assertNull(RefreshNote.after(before = listOf(3, 2, 1), after = listOf(2, 3, 1), failed = false))
        assertNull("Nothing was loaded before the refresh", RefreshNote.after(before = null, after = listOf(1), failed = false))
        assertNull("Nothing was loaded before or after the refresh", RefreshNote.after(before = null, after = null, failed = false))
        assertNull(RefreshNote.after(before = listOf(1), after = null, failed = false))
    }
}
