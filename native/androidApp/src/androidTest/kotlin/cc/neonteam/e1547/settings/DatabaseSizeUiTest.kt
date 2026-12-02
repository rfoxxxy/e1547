package cc.neonteam.e1547.settings

import android.text.format.Formatter
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import cc.neonteam.e1547.R
import cc.neonteam.e1547.feature.settings.DatabaseSizeRow
import cc.neonteam.e1547.feature.settings.DatabaseSizeService
import cc.neonteam.e1547.feature.settings.DatabaseSizeState
import cc.neonteam.e1547.probe.MediaProbeActivity
import cc.neonteam.e1547.theme.E1547Theme
import java.io.File
import java.util.UUID
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class DatabaseSizeUiTest {
    @get:Rule val compose = createAndroidComposeRule<MediaProbeActivity>()

    @Test fun rowShowsMeasuredPrivateFilesAndMissingFileRetryWithoutAZeroFallback(): Unit = runBlocking {
        val root = File(compose.activity.cacheDir, "database-size-${UUID.randomUUID()}").apply { mkdirs() }
        try {
            val main = File(root, "fixture.db").apply { writeBytes(ByteArray(4096)) }
            File(root, "fixture.db-wal").writeBytes(ByteArray(1024))
            File(root, "fixture.db-shm").writeBytes(ByteArray(512))
            File(root, "backup.json").writeBytes(ByteArray(8192))
            val service = DatabaseSizeService(main)
            var retried = false
            compose.runOnUiThread { compose.activity.setContent { E1547Theme {
                val state by service.state.collectAsState()
                Column(Modifier.safeDrawingPadding()) { DatabaseSizeRow(state, { retried = true }) }
            } } }
            compose.onNodeWithText(compose.activity.getString(R.string.database_size_loading)).assertIsDisplayed()
            service.measure()
            assertEquals(DatabaseSizeState.Available(5632), service.state.value)
            compose.onNodeWithText(Formatter.formatFileSize(compose.activity, 5632)).assertIsDisplayed()
            main.delete()
            service.measure()
            compose.onNodeWithText(compose.activity.getString(R.string.database_size_unavailable)).assertIsDisplayed()
            compose.onNodeWithText(Formatter.formatFileSize(compose.activity, 0)).assertDoesNotExist()
            compose.onNodeWithText(compose.activity.getString(R.string.action_retry)).performClick()
            compose.runOnIdle { assertTrue(retried) }
        } finally { root.deleteRecursively() }
    }
}
