package cc.neonteam.e1547.probe

import androidx.annotation.StringRes
import cc.neonteam.e1547.R

enum class MediaFixture(
    val fileName: String,
    @param:StringRes val label: Int,
    val isVideo: Boolean = false,
) {
    JPEG("sample.jpg", R.string.probe_jpeg),
    PNG("sample.png", R.string.probe_png),
    GIF("sample.gif", R.string.probe_gif),
    WEBP("sample.webp", R.string.probe_webp),
    LARGE_JPEG("large.jpg", R.string.probe_large_jpeg),
    MP4("sample.mp4", R.string.probe_mp4, true),
    WEBM("sample.webm", R.string.probe_webm, true);

    val assetUri: String get() = "file:///android_asset/media/$fileName"
}
