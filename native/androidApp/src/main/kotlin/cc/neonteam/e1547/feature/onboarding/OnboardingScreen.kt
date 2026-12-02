package cc.neonteam.e1547.feature.onboarding

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.ui.unit.IntOffset
import androidx.compose.foundation.Image
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.storage.ThemeMode
import cc.neonteam.e1547.theme.E1547Theme

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun OnboardingScreen(step: Int, theme: ThemeMode, onStep: (Int) -> Unit, onTheme: (ThemeMode) -> Unit,
    onComplete: () -> Unit, onAccount: () -> Unit, modifier: Modifier = Modifier) {
    BackHandler(step > 0) { onStep(step - 1) }
    Scaffold(modifier = modifier, bottomBar = {
        Row(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 20.dp, vertical = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            OutlinedButton(onClick = if (step > 0) ({ onStep(step - 1) }) else onComplete,
                modifier = Modifier.weight(1f).heightIn(min = 56.dp), shape = MaterialTheme.shapes.extraLarge) {
                Text(stringResource(if (step > 0) R.string.action_back else R.string.action_skip), style = MaterialTheme.typography.titleMedium)
            }
            Button(onClick = if (step < 2) ({ onStep(step + 1) }) else onComplete,
                modifier = Modifier.weight(1f).heightIn(min = 56.dp), shape = MaterialTheme.shapes.extraLarge) {
                Text(stringResource(if (step < 2) R.string.action_next else R.string.account_browse_guest),
                    style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
            }
        }
    }) { padding ->
        val spatial = MaterialTheme.motionScheme.defaultSpatialSpec<IntOffset>()
        val effects = MaterialTheme.motionScheme.defaultEffectsSpec<Float>()
        val travel = with(LocalDensity.current) { 40.dp.roundToPx() }
        AnimatedContent(targetState = step, modifier = Modifier.fillMaxSize().padding(padding), label = "onboarding_step",
            transitionSpec = {
                val direction = if (targetState > initialState) 1 else -1
                (slideInHorizontally(spatial) { travel * direction } + fadeIn(effects)) togetherWith
                    (slideOutHorizontally(spatial) { -travel * direction } + fadeOut(effects))
            }) { visibleStep ->
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(28.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            if (visibleStep == 0) Image(painterResource(R.drawable.ic_launcher_foreground), null, Modifier.size(120.dp))
            Text(stringResource(when (visibleStep) { 0 -> R.string.welcome_title; 1 -> R.string.theme_title; else -> R.string.onboarding_account_title }),
                style = MaterialTheme.typography.headlineMedium, textAlign = TextAlign.Center)
            Spacer(Modifier.height(16.dp))
            Text(stringResource(when (visibleStep) { 0 -> R.string.welcome_description; 1 -> R.string.theme_description; else -> R.string.onboarding_account_description }),
                style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
            Spacer(Modifier.height(32.dp))
            if (visibleStep == 1) ThemePicker(theme, onTheme)
            if (visibleStep == 2) FilledTonalButton(onClick = onAccount, modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp), shape = MaterialTheme.shapes.extraLarge) {
                Text(stringResource(R.string.account_sign_in), style = MaterialTheme.typography.titleMedium)
            }
        }
        }
    }
}

@Composable
fun ThemePicker(selected: ThemeMode, onSelect: (ThemeMode) -> Unit, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth().selectableGroup()) {
        ThemeMode.entries.forEach { mode ->
            Surface(color = if (selected == mode) MaterialTheme.colorScheme.secondaryContainer else MaterialTheme.colorScheme.surface,
                shape = MaterialTheme.shapes.medium, modifier = Modifier.fillMaxWidth().selectable(selected = selected == mode, role = Role.RadioButton, onClick = { onSelect(mode) })) {
                Row(Modifier.heightIn(min = 56.dp).padding(horizontal = 12.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                    RadioButton(selected = selected == mode, onClick = null)
                    Spacer(Modifier.width(12.dp))
                    Text(stringResource(when (mode) { ThemeMode.SYSTEM -> R.string.theme_system; ThemeMode.LIGHT -> R.string.theme_light; ThemeMode.DARK -> R.string.theme_dark; ThemeMode.AMOLED -> R.string.theme_amoled; ThemeMode.BLUE -> R.string.theme_blue }))
                }
            }
        }
    }
}

@Preview
@Composable private fun WelcomePreview() { E1547Theme { OnboardingScreen(0, ThemeMode.DARK, {}, {}, {}, {}) } }
