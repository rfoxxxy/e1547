package cc.neonteam.e1547.core.links

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.widget.Toast
import androidx.browser.customtabs.CustomTabsClient
import androidx.browser.customtabs.CustomTabsIntent
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.media.remoteMediaUrl

/** Browser-owned session. API credentials and private account headers never leave the API client. */
fun openExternalBrowser(context: Context, url: String) {
    val safe = remoteMediaUrl(url) ?: return
    val browserProbe = Intent(Intent.ACTION_VIEW, Uri.parse("https://")).addCategory(Intent.CATEGORY_BROWSABLE)
    val browsers = context.packageManager.queryIntentActivities(browserProbe, PackageManager.MATCH_DEFAULT_ONLY)
        .map { it.activityInfo.packageName }.filterNot { it == context.packageName }.distinct()
    val tabsPackage = CustomTabsClient.getPackageName(context, browsers)
    try {
        if (tabsPackage != null) {
            CustomTabsIntent.Builder().setShowTitle(true).build().apply { intent.setPackage(tabsPackage) }
                .launchUrl(context, Uri.parse(safe))
        } else {
            val browser = browsers.firstOrNull() ?: throw ActivityNotFoundException()
            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(safe)).addCategory(Intent.CATEGORY_BROWSABLE).setPackage(browser))
        }
    } catch (_: ActivityNotFoundException) {
        Toast.makeText(context, R.string.browser_unavailable, Toast.LENGTH_SHORT).show()
    }
}
