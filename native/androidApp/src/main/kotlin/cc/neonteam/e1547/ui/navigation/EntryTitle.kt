package cc.neonteam.e1547.ui.navigation

import androidx.compose.runtime.*

/** A screen's own title for its entry's top bar, replacing the destination's fixed title while set. */
class EntryTitleOwner { var text by mutableStateOf<String?>(null) }
val LocalEntryTitle = staticCompositionLocalOf<EntryTitleOwner?> { null }

@Composable
fun EntryTitle(text: String?) {
    val owner = LocalEntryTitle.current ?: return
    DisposableEffect(owner, text) {
        owner.text = text
        onDispose { if (owner.text == text) owner.text = null }
    }
}
