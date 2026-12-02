package cc.neonteam.e1547.ui.navigation

import androidx.compose.runtime.staticCompositionLocalOf

data class PresentationGate(val allowed: Boolean = true, val isAllowed: () -> Boolean = { true })
val LocalPresentationGate = staticCompositionLocalOf { PresentationGate() }
