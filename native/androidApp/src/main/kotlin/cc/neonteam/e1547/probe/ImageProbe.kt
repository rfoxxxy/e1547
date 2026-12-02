package cc.neonteam.e1547.probe

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.R
import coil3.request.ImageRequest
import me.saket.telephoto.zoomable.coil3.ZoomableAsyncImage

@Composable
fun ImageProbe(fixture: MediaFixture, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    var status by remember(fixture) { mutableIntStateOf(R.string.probe_image_loading) }
    val request = remember(context, fixture) {
        ImageRequest.Builder(context)
            .data(fixture.assetUri)
            .listener(
                onSuccess = { _, _ -> status = R.string.probe_image_ready },
                onError = { _, _ -> status = R.string.probe_image_failed },
            )
            .build()
    }
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        ZoomableAsyncImage(
            model = request,
            contentDescription = stringResource(fixture.label),
            modifier = Modifier.fillMaxWidth().weight(1f).testTag("zoomable_image"),
        )
        Text(
            stringResource(status),
            style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.testTag("image_status"),
        )
        Text(
            stringResource(R.string.probe_zoom_hint),
            style = MaterialTheme.typography.bodyMedium,
            modifier = Modifier.padding(16.dp),
        )
    }
}
