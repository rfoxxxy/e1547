package cc.neonteam.e1547.resources

import android.app.LocaleConfig
import android.app.LocaleManager
import android.content.Context
import android.content.res.Configuration
import android.os.LocaleList
import androidx.test.core.app.ApplicationProvider
import androidx.test.filters.SdkSuppress
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.resources.appQuantityString
import java.util.Locale
import org.junit.Assert.*
import org.junit.Test

class EnglishResourcesTest {
    private val context get() = ApplicationProvider.getApplicationContext<Context>()
    private fun localized(tags: String) = context.createConfigurationContext(Configuration(context.resources.configuration).apply {
        setLocales(LocaleList.forLanguageTags(tags))
    })

    @Test fun everyAppResourceHasEnglishFallbackAndValidPlaceholders() {
        val english = localized("en-US")
        for (tags in listOf("ru-RU", "ru-RU,en-US", "ar-EG", "ar-EG,en-US", "ja-JP", "ja-JP,en-US")) {
            val foreign = localized(tags)
            val originalLocales = foreign.resources.configuration.locales.toLanguageTags()
            for (field in R.string::class.java.fields.filter { it.type == Int::class.javaPrimitiveType }) {
                val id = field.getInt(null)
                assertEquals("English fallback: $tags ${field.name}", english.getString(id), foreign.getString(id))
                format(english.getString(id))
            }
            for (field in R.plurals::class.java.fields.filter { it.type == Int::class.javaPrimitiveType }) {
                val id = field.getInt(null)
                for (count in listOf(0, 1, 2, 5, 21, 101)) {
                    assertEquals("English plural: $tags ${field.name}=$count",
                        english.appQuantityString(id, count), foreign.appQuantityString(id, count))
                    format(foreign.appQuantityString(id, count))
                }
            }
            assertEquals(originalLocales, foreign.resources.configuration.locales.toLanguageTags())
        }
        val arabic = localized("ar-EG")
        assertEquals(String.format(Locale.forLanguageTag("ar-EG"), "%d posts", 21),
            arabic.appQuantityString(R.plurals.pool_posts_count, 21, 21))
        assertEquals("1 post", english.appQuantityString(R.plurals.pool_posts_count, 1, 1))
        assertEquals("2 posts", english.appQuantityString(R.plurals.pool_posts_count, 2, 2))
        assertEquals("1 account", english.appQuantityString(R.plurals.backup_account_count, 1, 1))
        assertEquals("1 new post", english.appQuantityString(R.plurals.follow_new_posts, 1, 1))
    }

    @Test @SdkSuppress(minSdkVersion = 33)
    fun onlyEnglishIsAdvertisedToSystemSettings() {
        assertEquals("en", LocaleConfig(context).supportedLocales?.toLanguageTags())
        assertNotNull(context.getSystemService(LocaleManager::class.java))
        // The test neither sets a locale nor installs a custom language preference.
        // Actual device/system selection is checked through Android Settings separately.
    }

    private fun format(value: String) {
        val matches = Regex("%(?:(\\d+)\\$)?[-#+ 0,(]*\\d*(?:\\.\\d+)?([a-zA-Z%])").findAll(value).filter { it.groupValues[2] != "%" }.toList()
        if (matches.isEmpty()) return
        val args = arrayOfNulls<Any>(matches.mapIndexed { index, match -> match.groupValues[1].toIntOrNull() ?: (index + 1) }.max())
        matches.forEachIndexed { index, match ->
            val position = (match.groupValues[1].toIntOrNull() ?: (index + 1)) - 1
            args[position] = when (match.groupValues[2].lowercase()) { "d", "o", "x" -> 2; "f", "e", "g", "a" -> 2.5; else -> "fixture" }
        }
        String.format(Locale.US, value, *args)
    }
}
