package cc.neonteam.e1547.ui.navigation

import androidx.compose.runtime.*

class SelectionBackOwner {
    var interceptor: (() -> Boolean)? = null
    fun handle(): Boolean = interceptor?.invoke() == true
}
val LocalSelectionBack = staticCompositionLocalOf<SelectionBackOwner?> { null }

/** Toolbar Back and the system Back handler honor the same current selection. */
@Composable
fun SelectionBackHandler(active: Boolean, hasSelection: () -> Boolean, clear: () -> Unit) {
    val owner = LocalSelectionBack.current
    val latestHasSelection by rememberUpdatedState(hasSelection)
    val latestClear by rememberUpdatedState(clear)
    DisposableEffect(owner, active) {
        val handler: () -> Boolean = { if (latestHasSelection()) { latestClear(); true } else false }
        if (active) owner?.interceptor = handler
        onDispose { if (owner?.interceptor === handler) owner.interceptor = null }
    }
}
