package cc.neonteam.e1547.feature.settings

import android.text.format.Formatter
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.media.CacheOperation
import cc.neonteam.e1547.core.media.CacheState

@Composable
fun CacheSetting(state: CacheState, onMeasure: () -> Unit, onClear: () -> Unit, modifier: Modifier = Modifier) {
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { onMeasure() }
    Column(modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(stringResource(R.string.settings_cache), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
        val size = state.bytes?.let { Formatter.formatFileSize(LocalContext.current, it) }
        Text(when (state.operation) {
            CacheOperation.CLEARING -> stringResource(R.string.cache_clearing)
            CacheOperation.MEASURING -> stringResource(R.string.cache_calculating)
            CacheOperation.IDLE -> size ?: stringResource(if (state.failed) R.string.cache_unavailable else R.string.cache_calculating)
        }, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.heightIn(min = 28.dp).semantics { liveRegion = LiveRegionMode.Polite })
        if (state.failed) Text(stringResource(R.string.cache_error), color = MaterialTheme.colorScheme.error,
            modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
        OutlinedButton(onClick = onClear, enabled = state.operation == CacheOperation.IDLE) { Text(stringResource(R.string.cache_clear)) }
        if (state.failed) TextButton(onClick = onMeasure, enabled = state.operation == CacheOperation.IDLE) { Text(stringResource(R.string.action_retry)) }
    }
}
