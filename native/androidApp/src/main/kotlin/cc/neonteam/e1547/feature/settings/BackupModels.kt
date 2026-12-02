package cc.neonteam.e1547.feature.settings

import cc.neonteam.e1547.core.identity.IdentityValidation
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.tasks.*
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

@Serializable data class NativeBackup(val format: String = FORMAT, val version: Int = VERSION, val createdAt: Long,
    val settings: BackupSettings, val identities: List<BackupIdentity>) {
    companion object { const val FORMAT = "cc.neonteam.e1547.android.backup"; const val VERSION = 1 }
}
/** Credentials, pending intents, folder grants and every privacy/lock setting are deliberately absent. */
@Serializable data class BackupSettings(val onboarded: Boolean = true, val activeIdentity: String? = null,
    val theme: String = "SYSTEM", val postLayout: String = "SQUARE", val tileSize: Int = 200, val showPostInfo: Boolean = false,
    val muted: Boolean = true, val videoQualityPixels: Long = 0, val upvoteFavorites: Boolean = false,
    val unseenFollowsOnly: Boolean = false, val developerMode: Boolean = false, val verboseLogs: Boolean = false, val showBetaUpdates: Boolean = false,
    val swipeToClose: Boolean = true) {
    fun applyTo(current: GlobalSettings, active: String?) = current.copy(onboarded = onboarded, activeIdentity = active, theme = ThemeMode.valueOf(theme),
        postLayout = PostLayout.valueOf(postLayout), tileSize = tileSize, showPostInfo = showPostInfo, muted = muted,
        videoQualityPixels = videoQualityPixels, upvoteFavorites = upvoteFavorites, unseenFollowsOnly = unseenFollowsOnly,
        developerMode = developerMode, verboseLogs = verboseLogs, showBetaUpdates = showBetaUpdates, swipeToClose = swipeToClose,
        pendingLink = null, pendingNotification = null, downloadDirectory = null)
    companion object {
        fun from(value: GlobalSettings) = BackupSettings(value.onboarded, value.activeIdentity, value.theme.name, value.postLayout.name,
            value.tileSize, value.showPostInfo, value.muted, value.videoQualityPixels, value.upvoteFavorites, value.unseenFollowsOnly,
            value.developerMode, value.verboseLogs, value.showBetaUpdates, value.swipeToClose)
    }
}
@Serializable data class BackupAccount(val homeTags: String, val blacklist: String, val perPage: Int, val gridColumns: Int,
    val blacklistLocal: Boolean, val writeHistory: Boolean, val trimHistory: Boolean, val pageSizeLocal: Boolean = false)
@Serializable data class BackupIdentity(val id: String, val host: String, val username: String, val preferences: BackupAccount,
    val follows: List<BackupFollow>, val history: List<BackupHistory>, val tasks: List<BackupTask>)
@Serializable data class BackupFollow(val id: Long, val expression: String, val type: String, val title: String?, val alias: String?,
    val latest: Long?, val unseen: Int, val thumbnail: String?, val updatedAt: Long?)
@Serializable data class BackupHistory(val id: Long, val visitedAt: Long, val link: String, val title: String?, val subtitle: String?,
    val category: String, val type: String, val thumbnails: List<String>)
@Serializable data class BackupTask(val id: Long, val ownerHost: String, val ownerUsername: String, val action: String, val postId: Long, val status: String, val error: String?,
    val createdAt: Long, val completedAt: Long?, val batchId: String, val fileName: String?, val upvoteAfterFavorite: Boolean,
    val remoteAttempted: Boolean, val remoteApplied: Boolean?, val requiresReconciliation: Boolean)

data class BackupCounts(val accounts: Int = 0, val follows: Int = 0, val history: Int = 0, val tasks: Int = 0) {
    companion object { fun from(value: NativeBackup) = BackupCounts(value.identities.size, value.identities.sumOf { it.follows.size }, value.identities.sumOf { it.history.size }, value.identities.sumOf { it.tasks.size }) }
}
data class BackupPreview(val backup: NativeBackup, val replacing: BackupCounts) { val incoming get() = BackupCounts.from(backup) }
class BackupException(val kind: BackupError) : Exception(kind.name)
enum class BackupError { INVALID, NEWER_VERSION, STORAGE, FINALIZING }

object BackupCodec {
    private val json = Json { encodeDefaults = true }
    fun encode(value: NativeBackup): String { validate(value); return json.encodeToString(NativeBackup.serializer(), value) }
    fun decode(text: String): NativeBackup {
        try {
            val root = json.parseToJsonElement(text).jsonObject
            if (root["format"]?.jsonPrimitive?.content != NativeBackup.FORMAT) throw BackupException(BackupError.INVALID)
            val version = root["version"]?.jsonPrimitive?.int ?: throw BackupException(BackupError.INVALID)
            if (version > NativeBackup.VERSION) throw BackupException(BackupError.NEWER_VERSION)
            return json.decodeFromJsonElement(NativeBackup.serializer(), root).also(::validate)
        } catch (error: BackupException) { throw error }
        catch (_: Exception) { throw BackupException(BackupError.INVALID) }
    }
    fun validate(value: NativeBackup) {
        try {
            require(value.format == NativeBackup.FORMAT && value.version == NativeBackup.VERSION && value.createdAt >= 0)
            require(value.identities.isNotEmpty())
            val settings = value.settings
            ThemeMode.valueOf(settings.theme); PostLayout.valueOf(settings.postLayout)
            require(settings.tileSize > 0 && settings.videoQualityPixels >= 0)
            require(value.identities.map { it.id }.toSet().size == value.identities.size)
            require(value.identities.map { it.host to it.username }.toSet().size == value.identities.size)
            require(settings.activeIdentity == null || value.identities.any { it.id == settings.activeIdentity })
            val followIds = mutableSetOf<Long>(); val historyIds = mutableSetOf<Long>(); val taskIds = mutableSetOf<Long>()
            value.identities.forEach { owner ->
                require(owner.id.isNotBlank() && owner.host == IdentityValidation.normalizeHost(owner.host))
                require(owner.username.none { it.isISOControl() })
                require(owner.preferences.perPage > 0 && owner.preferences.gridColumns > 0)
                require(owner.follows.map { it.expression }.toSet().size == owner.follows.size)
                owner.follows.forEach { row ->
                    require(row.id > 0 && followIds.add(row.id) && row.expression.isNotBlank() && row.unseen >= 0 && (row.latest == null || row.latest > 0))
                    SavedExpressionType.valueOf(row.type)
                    row.thumbnail?.let { require(safeUrl(it)) }
                }
                owner.history.forEach { row ->
                    require(row.id > 0 && historyIds.add(row.id) && row.visitedAt >= 0 && safeUrl(row.link))
                    require(row.category in setOf("ITEMS", "SEARCHES") && row.type in setOf("POSTS", "POOLS", "TOPICS", "USERS", "WIKIS"))
                    require(row.thumbnails.all(::safeUrl))
                }
                owner.tasks.forEach { row ->
                    require(row.id > 0 && taskIds.add(row.id) && row.postId > 0 && row.createdAt >= 0 && row.batchId.isNotBlank())
                    require(row.ownerHost == IdentityValidation.normalizeHost(row.ownerHost) && row.ownerUsername.none { it.isISOControl() })
                    TaskAction.valueOf(row.action); TaskStatus.valueOf(row.status); row.error?.let(TaskError::valueOf)
                    require(row.completedAt == null || row.completedAt >= 0)
                }
            }
        } catch (_: Exception) { throw BackupException(BackupError.INVALID) }
    }
    private fun safeUrl(value: String): Boolean = runCatching { java.net.URI(value).let { it.scheme in setOf("http", "https") && !it.host.isNullOrBlank() && it.rawUserInfo == null } }.getOrDefault(false)
    /** Signed media links are reloaded after sign-in rather than copied into the backup. */
    fun publicMediaLink(value: String?): String? = value?.takeIf { safeUrl(it) && java.net.URI(it).rawQuery == null && java.net.URI(it).rawFragment == null }
}
