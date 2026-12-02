package cc.neonteam.e1547.feature.settings

import android.text.format.Formatter
import androidx.compose.material3.ListItem
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import cc.neonteam.e1547.R

@Composable
fun DatabaseSizeRow(state: DatabaseSizeState, onRefresh: () -> Unit, modifier: Modifier = Modifier) {
    val value = when (state) {
        DatabaseSizeState.Loading -> stringResource(R.string.database_size_loading)
        DatabaseSizeState.Unavailable -> stringResource(R.string.database_size_unavailable)
        DatabaseSizeState.Failed -> stringResource(R.string.database_size_failed)
        is DatabaseSizeState.Available -> Formatter.formatFileSize(LocalContext.current, state.bytes)
    }
    ListItem(content = { Text(stringResource(R.string.database_size_title)) }, supportingContent = { Text(value) },
        trailingContent = {
            if (state == DatabaseSizeState.Unavailable || state == DatabaseSizeState.Failed) {
                TextButton(onClick = onRefresh) { Text(stringResource(R.string.action_retry)) }
            }
        }, modifier = modifier)
}
