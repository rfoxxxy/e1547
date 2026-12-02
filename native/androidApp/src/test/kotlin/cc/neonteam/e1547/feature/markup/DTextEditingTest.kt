package cc.neonteam.e1547.feature.markup

import androidx.compose.ui.text.TextRange
import androidx.compose.foundation.text.input.TextFieldState
import org.junit.Assert.assertEquals
import org.junit.Test

class DTextEditingTest {
    @Test fun wrapsReversedUnicodeSelectionAndKeepsSurroundingDraft() {
        val state = TextFieldState("猫 🎉 end", TextRange(4, 2))
        DTextEditing.enclose(state, "[b]", "[/b]")
        assertEquals("猫 [b]🎉[/b] end", state.text.toString())
        assertEquals(TextRange(7), state.selection)
    }
    @Test fun insertsLinkAtCaretWithoutDroppingDraft() {
        val state = TextFieldState("before after", TextRange(7))
        DTextEditing.enclose(state, "\"", "\":[https://example.test]", "link")
        assertEquals("before \"link\":[https://example.test]after", state.text.toString())
        assertEquals(TextRange(12), state.selection)
    }
}
