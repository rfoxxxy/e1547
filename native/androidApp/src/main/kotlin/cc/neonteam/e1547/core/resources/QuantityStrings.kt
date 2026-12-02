package cc.neonteam.e1547.core.resources

import android.content.Context
import android.content.res.Configuration
import android.content.res.Resources
import androidx.annotation.PluralsRes
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.core.os.LocaleListCompat
import cc.neonteam.e1547.R
import java.util.Locale
import org.xmlpull.v1.XmlPullParser

/** Android otherwise applies the device's plural grammar to an English fallback resource.
 * Resolve only the quantity template in a supported language; never change the app/system locale.
 */
private fun Context.quantityResources(): Resources {
    val supported = resources.getXml(R.xml.locales_config).use { xml ->
        buildList {
            while (xml.next() != XmlPullParser.END_DOCUMENT) {
                if (xml.eventType == XmlPullParser.START_TAG && xml.name == "locale") {
                    add(Locale.forLanguageTag(xml.getAttributeValue("http://schemas.android.com/apk/res/android", "name")))
                }
            }
        }
    }
    val preferred = resources.configuration.locales
    val language = (0 until preferred.size()).map { preferred[it] }.firstOrNull { desired ->
        supported.any { LocaleListCompat.matchesLanguageAndScript(it, desired) }
    } ?: supported.first()
    if (language == preferred[0]) return resources
    return createConfigurationContext(Configuration(resources.configuration).apply { setLocale(language) }).resources
}

fun Context.appQuantityString(@PluralsRes id: Int, quantity: Int, vararg args: Any): String {
    val template = quantityResources().getQuantityString(id, quantity)
    return if (args.isEmpty()) template else String.format(resources.configuration.locales[0], template, *args)
}

@Composable
fun appPluralStringResource(@PluralsRes id: Int, quantity: Int, vararg args: Any): String {
    val context = LocalContext.current
    val configuration = LocalConfiguration.current
    val resources = remember(context, configuration) { context.quantityResources() }
    val template = resources.getQuantityString(id, quantity)
    return if (args.isEmpty()) template else String.format(configuration.locales[0], template, *args)
}
