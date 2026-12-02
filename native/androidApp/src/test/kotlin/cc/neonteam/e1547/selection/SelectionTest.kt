package cc.neonteam.e1547.selection

import cc.neonteam.e1547.core.selection.allAvailableSelected
import cc.neonteam.e1547.core.selection.toggleAvailableSelection
import org.junit.Assert.*
import org.junit.Test

class SelectionTest {
    @Test fun matchingCountsDoNotProveTheAvailableSetIsSelected() {
        val available = listOf("account-a:1", "account-a:2")
        val partial = setOf("account-a:1", "account-b:1")
        assertFalse(allAvailableSelected(available, partial))
        val all = toggleAvailableSelection(available, partial)
        assertEquals(setOf("account-a:1", "account-a:2", "account-b:1"), all)
        assertTrue(allAvailableSelected(available, all))
        assertEquals(setOf("account-b:1"), toggleAvailableSelection(available, all))
    }
    @Test fun duplicateRowsAndHiddenSelectionsDoNotChangeToggleSemantics() {
        val visible = listOf(1L, 1L, 2L)
        val selected = listOf(1L, 2L, 99L)
        assertTrue(allAvailableSelected(visible, selected))
        assertEquals(setOf(99L), toggleAvailableSelection(visible, selected))
        assertEquals(setOf(1L, 2L, 99L), toggleAvailableSelection(visible, listOf(99L)))
    }
    @Test fun emptyScopeIsNotAllSelectedAndLeavesExistingSelectionAlone() {
        assertFalse(allAvailableSelected(emptyList<Long>(), listOf(7L)))
        assertEquals(setOf(7L), toggleAvailableSelection(emptyList(), listOf(7L)))
        assertFalse(allAvailableSelected(emptyList<Long>(), emptyList()))
    }
}
