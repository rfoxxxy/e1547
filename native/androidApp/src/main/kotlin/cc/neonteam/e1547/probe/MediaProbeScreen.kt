package cc.neonteam.e1547.probe

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.R
import cc.neonteam.e1547.theme.E1547Theme
import cc.neonteam.e1547.ui.navigation.FullscreenDialog
import coil3.compose.AsyncImage

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MediaProbeScreen(modifier: Modifier = Modifier) {
    var selectedName by rememberSaveable { mutableStateOf<String?>(null) }
    val selected = MediaFixture.entries.firstOrNull { it.name == selectedName }

    Scaffold(
        modifier = modifier,
        topBar = { TopAppBar(title = { Text(stringResource(R.string.app_name)) }) },
    ) { padding ->
        LazyVerticalGrid(
            columns = GridCells.Adaptive(160.dp),
            modifier = Modifier.fillMaxSize().padding(padding).testTag("media_grid"),
            contentPadding = PaddingValues(start = 12.dp, end = 12.dp, bottom = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            item(key = "introduction", span = { GridItemSpan(maxLineSpan) }) {
                Column(Modifier.padding(top = 4.dp, bottom = 12.dp)) {
                    Text(stringResource(R.string.probe_title), style = MaterialTheme.typography.headlineSmall)
                    Text(
                        stringResource(R.string.probe_description),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(top = 4.dp),
                    )
                }
            }
            items(MediaFixture.entries, key = { it.name }) { fixture ->
                FixtureTile(fixture, onClick = { selectedName = fixture.name })
            }
        }
    }

    if (selected != null) {
        FixtureViewer(selected, onClose = { selectedName = null })
    }
}

@Composable
private fun FixtureTile(fixture: MediaFixture, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val label = stringResource(fixture.label)
    val openLabel = stringResource(R.string.probe_open, label)
    Box(
        modifier = modifier.fillMaxWidth().aspectRatio(0.85f)
            .clip(RoundedCornerShape(8.dp))
            .clickable(onClickLabel = openLabel, onClick = onClick)
            .testTag("fixture_${fixture.name}"),
    ) {
        AsyncImage(
            model = if (fixture.isVideo) MediaFixture.JPEG.assetUri else fixture.assetUri,
            contentDescription = openLabel,
            contentScale = ContentScale.Crop,
            modifier = Modifier.fillMaxSize(),
        )
        Surface(
            color = MaterialTheme.colorScheme.surface.copy(alpha = 0.92f),
            shape = RoundedCornerShape(topEnd = 8.dp),
            modifier = Modifier.align(Alignment.BottomStart),
        ) {
            Text(
                label,
                style = MaterialTheme.typography.labelLarge,
                color = if (fixture.isVideo) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.padding(horizontal = 10.dp, vertical = 8.dp),
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FixtureViewer(fixture: MediaFixture, onClose: () -> Unit) {
    FullscreenDialog(
        onDismissRequest = onClose,
    ) {
        Scaffold(
            modifier = Modifier.fillMaxSize().testTag("media_viewer"),
            topBar = {
                TopAppBar(
                    title = { Text(stringResource(fixture.label)) },
                    navigationIcon = {
                        TextButton(onClick = onClose, modifier = Modifier.testTag("close_viewer")) {
                            Text(stringResource(R.string.probe_close))
                        }
                    },
                )
            },
        ) { padding ->
            if (fixture.isVideo) {
                VideoProbe(fixture, Modifier.fillMaxSize().padding(padding))
            } else {
                ImageProbe(fixture, Modifier.fillMaxSize().padding(padding))
            }
        }
    }
}

@Preview(showBackground = true)
@Composable
private fun MediaProbePreview() {
    E1547Theme { MediaProbeScreen() }
}
