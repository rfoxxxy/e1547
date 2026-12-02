package cc.neonteam.e1547.core.storage

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.longPreferencesKey
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine

private val Context.preferences by preferencesDataStore(name = "settings")

enum class ThemeMode { SYSTEM, LIGHT, DARK, AMOLED, BLUE }
enum class PostLayout { SQUARE, MASONRY, COMIC, TIMELINE }
data class GlobalSettings(
    val onboarded: Boolean = false,
    val activeIdentity: String? = null,
    val theme: ThemeMode = ThemeMode.SYSTEM,
    val pendingLink: String? = null,
    val postLayout: PostLayout = PostLayout.SQUARE,
    val tileSize: Int = 200,
    val showPostInfo: Boolean = false,
    val muted: Boolean = true,
    val videoQualityPixels: Long = 0,
    val upvoteFavorites: Boolean = false,
    val pendingNotification: String? = null,
    val unseenFollowsOnly: Boolean = false,
    val developerMode: Boolean = false,
    val verboseLogs: Boolean = false,
    val showBetaUpdates: Boolean = false,
    val downloadDirectory: String? = null,
    val secureDisplay: Boolean = false,
    val incognitoKeyboard: Boolean = false,
    /** The reference's "Swipe to close": dragging a post down closes it. */
    val swipeToClose: Boolean = true,
)

@Singleton
class GlobalPreferences internal constructor(private val store: DataStore<Preferences>) {
    @Inject constructor(@ApplicationContext context: Context) : this(context.preferences)
    private val onboarded = booleanPreferencesKey("onboarding_complete")
    private val active = stringPreferencesKey("active_identity")
    private val theme = stringPreferencesKey("theme")
    private val pendingLink = stringPreferencesKey("pending_link")
    private val notification = stringPreferencesKey("pending_notification")
    private val unseenOnly = booleanPreferencesKey("unseen_follows_only")
    private val developerMode = booleanPreferencesKey("developer_mode")
    private val verboseLogs = booleanPreferencesKey("verbose_logs")
    private val showBetaUpdates = booleanPreferencesKey("show_beta_updates")
    private val downloadDirectory = stringPreferencesKey("download_directory")
    private val secureDisplay = booleanPreferencesKey("secure_display")
    private val incognitoKeyboard = booleanPreferencesKey("incognito_keyboard")
    private val postLayout = stringPreferencesKey("post_layout")
    private val tileSize = intPreferencesKey("tile_size")
    private val showPostInfo = booleanPreferencesKey("show_post_info")
    private val muted = booleanPreferencesKey("muted")
    private val upvoteFavorites = booleanPreferencesKey("upvote_favorites")
    private val videoQuality = longPreferencesKey("video_quality_pixels")
    private val swipeToClose = booleanPreferencesKey("swipe_to_close")
    private val projection = MutableStateFlow<GlobalSettings?>(null)
    private val storedSettings = store.data.map {
        GlobalSettings(it[onboarded] ?: false, it[active], ThemeMode.entries.firstOrNull { mode -> mode.name == it[theme] } ?: ThemeMode.SYSTEM, it[pendingLink],
            PostLayout.entries.firstOrNull { mode -> mode.name == it[postLayout] } ?: PostLayout.SQUARE,
            it[tileSize]?.takeIf { size -> size > 0 } ?: 200, it[showPostInfo] ?: false, it[muted] ?: true, it[videoQuality] ?: 0L, it[upvoteFavorites] ?: false, it[notification], it[unseenOnly] ?: false, it[developerMode] ?: false, it[verboseLogs] ?: false, it[showBetaUpdates] ?: false, it[downloadDirectory], it[secureDisplay] ?: false, it[incognitoKeyboard] ?: false, it[swipeToClose] ?: true)
    }
    val settings = combine(storedSettings, projection) { stored, pending -> pending ?: stored }
    fun projectRestore(value: GlobalSettings) { projection.value = value }
    suspend fun finishRestore(value: GlobalSettings) {
        store.edit {
            it[onboarded] = value.onboarded
            value.activeIdentity?.let { id -> it[active] = id } ?: it.remove(active)
            it[theme] = value.theme.name; it[postLayout] = value.postLayout.name; it[tileSize] = value.tileSize
            it[showPostInfo] = value.showPostInfo; it[muted] = value.muted; it[videoQuality] = value.videoQualityPixels
            it[upvoteFavorites] = value.upvoteFavorites; it[swipeToClose] = value.swipeToClose; it[unseenOnly] = value.unseenFollowsOnly
            it[developerMode] = value.developerMode; it[verboseLogs] = value.verboseLogs; it[showBetaUpdates] = value.showBetaUpdates
            it.remove(pendingLink); it.remove(notification); it.remove(downloadDirectory)
            // Device privacy preferences and the separate lock policy are never imported or weakened.
        }
        projection.value = null
    }
    suspend fun secureDisplay(value: Boolean) { store.edit { it[secureDisplay] = value } }
    suspend fun incognitoKeyboard(value: Boolean) { store.edit { it[incognitoKeyboard] = value } }
    suspend fun downloadDirectory(value: String?) { store.edit { if (value == null) it.remove(downloadDirectory) else it[downloadDirectory] = value } }
    suspend fun developerMode(value: Boolean) { store.edit { it[developerMode] = value } }
    suspend fun verboseLogs(value: Boolean) { store.edit { it[verboseLogs] = value } }
    suspend fun showBetaUpdates(value: Boolean) { store.edit { it[showBetaUpdates] = value } }
    suspend fun unseenOnly(value: Boolean) { store.edit { it[unseenOnly] = value } }
    suspend fun retainNotification(value: String) { store.edit { it[notification] = value; it.remove(pendingLink) } }
    suspend fun consumeNotification(value: String) { store.edit { if (it[notification] == value) it.remove(notification) } }
    suspend fun upvoteFavorites(value: Boolean) { store.edit { it[upvoteFavorites] = value } }
    suspend fun swipeToClose(value: Boolean) { store.edit { it[swipeToClose] = value } }
    suspend fun postLayout(value: PostLayout) { store.edit { it[postLayout] = value.name } }
    suspend fun tileSize(value: Int) { require(value > 0); store.edit { it[tileSize] = value } }
    suspend fun showPostInfo(value: Boolean) { store.edit { it[showPostInfo] = value } }
    suspend fun videoQuality(pixels: Long) { require(pixels >= 0); store.edit { it[videoQuality] = pixels } }
    suspend fun muted(value: Boolean) { store.edit { it[muted] = value } }
    suspend fun finishOnboarding() { store.edit { it[onboarded] = true } }
    suspend fun activate(id: String) { store.edit { it[active] = id } }
    suspend fun theme(value: ThemeMode) { store.edit { it[theme] = value.name } }
    suspend fun retainLink(value: String) { store.edit { it[pendingLink] = value; it.remove(notification) } }
    suspend fun consumeLink(value: String) { store.edit { if (it[pendingLink] == value) it.remove(pendingLink) } }
}
