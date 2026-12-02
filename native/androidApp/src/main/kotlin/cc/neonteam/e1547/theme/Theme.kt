package cc.neonteam.e1547.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import cc.neonteam.e1547.core.storage.ThemeMode

private val DarkColors = darkColorScheme(
    primary = Color(0xFFFCB328), onPrimary = Color(0xFF302000),
    primaryContainer = Color(0xFF5D4100), onPrimaryContainer = Color(0xFFFFDFA0),
    secondary = Color(0xFFD8C3A2), onSecondary = Color(0xFF3B2D14), secondaryContainer = Color(0xFF51452F), onSecondaryContainer = Color(0xFFF5E0BD), background = Color(0xFF141414), onBackground = Color(0xFFE8E2DA),
    surface = Color(0xFF141414), onSurface = Color(0xFFE8E2DA),
    surfaceContainerLowest = Color(0xFF0F0F0F), surfaceContainerLow = Color(0xFF1B1B1B),
    surfaceContainer = Color(0xFF202020), surfaceContainerHigh = Color(0xFF292929), surfaceContainerHighest = Color(0xFF333333),
    surfaceDim = Color(0xFF141414), surfaceBright = Color(0xFF393939), surfaceVariant = Color(0xFF45413B), onSurfaceVariant = Color(0xFFCCC5BC),
    outline = Color(0xFF978E80), outlineVariant = Color(0xFF4B4741), surfaceTint = Color(0xFFFCB328),
    inverseSurface = Color(0xFFE8E2DA), inverseOnSurface = Color(0xFF302E2A), inversePrimary = Color(0xFF795900),
    tertiary = Color(0xFFACCEAF), onTertiary = Color(0xFF16381D), tertiaryContainer = Color(0xFF2F5034), onTertiaryContainer = Color(0xFFC8ECCD),
)
private val LightColors = lightColorScheme(
    primary = Color(0xFF795900), onPrimary = Color.White,
    primaryContainer = Color(0xFFFFDFA0), onPrimaryContainer = Color(0xFF302000),
    secondary = Color(0xFF6C5C40), onSecondary = Color.White, secondaryContainer = Color(0xFFF5E0BD), onSecondaryContainer = Color(0xFF251B09), background = Color(0xFFFFF9F1), onBackground = Color(0xFF1F1D1A), surface = Color(0xFFFFF9F1), onSurface = Color(0xFF1F1D1A),
    surfaceContainerLowest = Color.White, surfaceContainerLow = Color(0xFFFFF3E8),
    surfaceContainer = Color(0xFFF3EDE5), surfaceContainerHigh = Color(0xFFEDE7DF), surfaceContainerHighest = Color(0xFFE6E0D8),
    surfaceDim = Color(0xFFDED8D0), surfaceBright = Color(0xFFFFF9F1), surfaceVariant = Color(0xFFECE1CD), onSurfaceVariant = Color(0xFF4B453B),
    outline = Color(0xFF7C7467), outlineVariant = Color(0xFFCEC5B7), surfaceTint = Color(0xFF795900),
    inverseSurface = Color(0xFF33302B), inverseOnSurface = Color(0xFFF5EDE2), inversePrimary = Color(0xFFFCB328),
    tertiary = Color(0xFF466651), onTertiary = Color.White, tertiaryContainer = Color(0xFFC8ECCD), onTertiaryContainer = Color(0xFF092012),
)

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun E1547Theme(mode: ThemeMode = ThemeMode.DARK, content: @Composable () -> Unit) {
    val dark = when (mode) { ThemeMode.SYSTEM -> isSystemInDarkTheme(); ThemeMode.DARK, ThemeMode.AMOLED, ThemeMode.BLUE -> true; ThemeMode.LIGHT -> false }
    val colors = when (mode) {
        ThemeMode.AMOLED -> DarkColors.copy(background = Color.Black, surface = Color.Black, surfaceDim = Color.Black,
            surfaceContainerLowest = Color.Black, surfaceContainerLow = Color(0xFF0B0B0B), surfaceContainer = Color(0xFF141414))
        ThemeMode.BLUE -> DarkColors.copy(background = Color(0xFF0F213C), surface = Color(0xFF0F213C), surfaceDim = Color(0xFF0F213C),
            surfaceContainerLowest = Color(0xFF09172D), surfaceContainerLow = Color(0xFF142B4A), surfaceContainer = Color(0xFF1F3C67),
            surfaceContainerHigh = Color(0xFF284872), surfaceContainerHighest = Color(0xFF31557E), surfaceBright = Color(0xFF385E87),
            surfaceVariant = Color(0xFF32445D), onSurfaceVariant = Color(0xFFD0DAE8), outline = Color(0xFF8E9FB6), outlineVariant = Color(0xFF405976))
        else -> if (dark) DarkColors else LightColors
    }
    MaterialExpressiveTheme(colorScheme = colors, content = content)
}
