package cc.neonteam.e1547.feature.settings

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.R

@Composable
fun VideoSettings(muted: Boolean, pixels: Long, onMuted: (Boolean) -> Unit, onQuality: (Long) -> Unit) {
    val qualities = listOf(0L to R.string.media_source, 307_200L to R.string.media_standard, 921_600L to R.string.media_high,
        2_073_600L to R.string.media_full, 8_294_400L to R.string.media_ultra)
    var expanded by remember { mutableStateOf(false) }
    Column {
        Text(stringResource(R.string.settings_media), Modifier.padding(16.dp), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
        ListItem(content = { Text(stringResource(R.string.settings_mute_videos)) }, trailingContent = { Switch(muted, onMuted) })
        Box {
            ListItem(content = { Text(stringResource(R.string.media_quality)) }, supportingContent = {
                Text(stringResource(qualities.firstOrNull { it.first == pixels }?.second ?: R.string.media_source))
            }, modifier = Modifier.clickable { expanded = true })
            DropdownMenu(expanded, { expanded = false }) {
                qualities.forEach { (value, label) ->
                    DropdownMenuItem(text = { Text(stringResource(label)) }, onClick = { onQuality(value); expanded = false },
                        leadingIcon = { RadioButton(value == pixels, null) })
                }
            }
        }
    }
}
