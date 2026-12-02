package cc.neonteam.e1547.about

import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import android.content.Context
import cc.neonteam.e1547.feature.about.OriginalProjectDonor
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AboutAssetsTest {
    @Test fun bundledOriginalSupportersRemainAvailableWithoutNetwork() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val text = context.assets.open("about/original-project-donors.json").bufferedReader().use { it.readText() }
        val donors = Json { ignoreUnknownKeys = true }.decodeFromString<List<OriginalProjectDonor>>(text)
        assertTrue(donors.isNotEmpty())
        assertTrue(donors.all { it.name.isNotBlank() })
        assertEquals(donors.size, donors.map { it.name }.toSet().size)
    }
    @Test fun completeGPLAndNativeApacheLicenseTextsArePackaged() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val gpl = context.assets.open("about/e1547-LICENSE.txt").bufferedReader().use { it.readText() }
        val apache = context.assets.open("about/Apache-2.0.txt").bufferedReader().use { it.readText() }
        assertTrue(gpl.contains("GNU GENERAL PUBLIC LICENSE")); assertTrue(gpl.contains("END OF TERMS AND CONDITIONS"))
        assertTrue(apache.contains("Apache License")); assertTrue(apache.contains("END OF TERMS AND CONDITIONS"))
    }
}
