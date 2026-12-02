package cc.neonteam.e1547.core.background

import android.Manifest
import cc.neonteam.e1547.core.resources.appQuantityString
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.core.app.NotificationCompat
import cc.neonteam.e1547.MainActivity
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.identity.IdentityRepository
import cc.neonteam.e1547.core.links.*
import cc.neonteam.e1547.core.media.imageRequest
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.feature.blacklist.BlacklistMatcher
import cc.neonteam.e1547.feature.posts.blacklistProjection
import coil3.SingletonImageLoader
import coil3.toBitmap
import coil3.request.allowHardware
import coil3.request.SuccessResult
import dagger.hilt.android.qualifiers.ApplicationContext
import e1547.api.ApiClient
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

@Singleton
class FollowNotifications @Inject constructor(@ApplicationContext private val context: Context,
    private val database: AppDatabase, private val identities: IdentityRepository) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val mutex = Mutex()
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val started = java.util.concurrent.atomic.AtomicBoolean(false)
    fun start() {
        if (!started.compareAndSet(false, true)) return
        manager.createNotificationChannel(NotificationChannel(CHANNEL, context.getString(R.string.follow_channel), NotificationManager.IMPORTANCE_DEFAULT))
        scope.launch {
            combine(database.followNotifications().observe(), identities.identities) { records, accounts -> records to accounts }
                .collect { (_, accounts) ->
                    val allowed = accounts.map { "follow:${it.id}" }.toSet()
                    manager.activeNotifications.filter { it.tag?.startsWith("follow:") == true && it.tag !in allowed }.forEach { manager.cancel(it.tag, it.id) }
                    try { drain() } catch (error: Exception) { if (error is CancellationException) throw error }
                }
        }
    }
    fun retryDelivery() { scope.launch { drain() } }
    suspend fun drain() = mutex.withLock {
        val dao = database.followNotifications()
        val posted = mutableMapOf<String, MutableSet<Int>>()
        for (record in dao.pending()) {
            currentCoroutineContext().ensureActive()
            val tag = "follow:${record.identityId}"
            if (record.unseen <= 0) {
                manager.cancel(tag, record.followId.toInt())
                dao.discardCancellation(record.followId, record.token)
                summary(record.identityId, posted[record.identityId].orEmpty())
                continue
            }
            if (!manager.areNotificationsEnabled() || Build.VERSION.SDK_INT >= 33 && context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) { dao.acknowledge(record.followId, record.token); continue }
            val follow = database.savedExpressions().findId(record.identityId, record.followId)
            if (follow == null || follow.type != SavedExpressionType.NOTIFY || follow.unseen <= 0) {
                manager.cancel(tag, record.followId.toInt()); dao.acknowledge(record.followId, record.token); summary(record.identityId, posted[record.identityId].orEmpty()); continue
            }
            val identity = database.identities().summaries().firstOrNull { it.id == record.identityId } ?: continue
            if (identity.host != record.ownerHost || identity.username != record.ownerUsername) {
                manager.cancel(tag, record.followId.toInt())
                dao.acknowledge(record.followId, record.token)
                summary(record.identityId, posted[record.identityId].orEmpty())
                continue
            }
            if (manager.activeNotifications.any { it.tag == tag && it.id == record.followId.toInt() && it.notification.extras.getString(EVENT_TOKEN) == record.token }) {
                dao.acknowledge(record.followId, record.token)
                summary(record.identityId, posted[record.identityId].orEmpty())
                continue
            }
            val config = ApiSessionProvider.config(identity.host, identity.username, identities.secrets(identity.id))
            val client = ApiClient(config)
            val session = NativeSession(0, identity, client, config)
            val bitmap = try {
                // A changed denylist must be checked before any thumbnail bytes are requested.
                val post = record.latest?.let { client.awaitPost(it).post }
                val rules = identities.currentPreferences(identity.id)?.blacklist?.lines().orEmpty()
                if (post == null || BlacklistMatcher.denies(post.blacklistProjection(), rules)) null
                else (SingletonImageLoader.get(context).execute(imageRequest(context, session, post.sampleUrl ?: post.previewUrl, 256).newBuilder().allowHardware(false).build()) as? SuccessResult)
                    ?.image?.toBitmap()
            } finally { client.close() }
            currentCoroutineContext().ensureActive()
            if (database.identities().identity(identity.id)?.revision != identity.revision || dao.pending().none { it.followId == record.followId && it.token == record.token }) continue
            val currentFollow = database.savedExpressions().findId(record.identityId, record.followId)
            if (currentFollow == null || currentFollow.type != SavedExpressionType.NOTIFY || currentFollow.unseen <= 0) {
                manager.cancel(tag, record.followId.toInt()); dao.acknowledge(record.followId, record.token); summary(record.identityId, posted[record.identityId].orEmpty()); continue
            }
            if (dao.attempt(record.followId, record.token) == 0) continue
            val route = NotificationRoute(record.identityId, record.expression, record.latest.takeIf { record.delta == 1 })
            val notification = NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_follows).setContentTitle(record.title)
                .setContentText(context.appQuantityString(R.plurals.follow_new_posts, record.delta, record.delta))
                .setContentIntent(intent(route, record.followId)).setAutoCancel(true).setOnlyAlertOnce(record.attempted).setSilent(record.attempted)
                .addExtras(Bundle().apply { putString(EVENT_TOKEN, record.token) })
                .setGroup(tag).setLargeIcon(bitmap).build()
            manager.notify(tag, record.followId.toInt(), notification)
            posted.getOrPut(record.identityId) { mutableSetOf() }.add(record.followId.toInt())
            dao.acknowledge(record.followId, record.token)
            summary(record.identityId, posted[record.identityId].orEmpty())
        }
    }
    private suspend fun summary(identityId: String, justPosted: Set<Int> = emptySet()) {
        val tag = "follow:$identityId"
        val snapshot = manager.activeNotifications.filter { it.tag == tag }
        val active = snapshot.filter { it.id != SUMMARY }.map { it.id }.toSet() + justPosted
        val owner = database.identities().summaries().firstOrNull { it.id == identityId }
        val records = database.followNotifications().active(identityId).filter { it.followId.toInt() in active && it.ownerHost == owner?.host && it.ownerUsername == owner.username }
        if (records.size <= 3) {
            if (snapshot.none { it.id == SUMMARY }) return
            val remaining = records.map { it.followId.toInt() }.toSet()
            snapshot.filter { it.id in remaining && it.notification.group == tag }.forEach { child ->
                manager.notify(tag, child.id, NotificationCompat.Builder(context, child.notification)
                    .setGroup("$tag:individual:${child.id}").setOnlyAlertOnce(true).setSilent(true).build())
            }
            // Android cancels grouped children with their summary. Wait for OS regrouping before removal.
            val detached = withTimeoutOrNull(5_000) {
                while (manager.activeNotifications.any { it.tag == tag && it.id in remaining && it.notification.group == tag }) delay(16)
                true
            } == true
            if (detached) manager.cancel(tag, SUMMARY)
            return
        }
        snapshot.filter { it.id in records.map { row -> row.followId.toInt() } && it.notification.group != tag }.forEach { child ->
            manager.notify(tag, child.id, NotificationCompat.Builder(context, child.notification)
                .setGroup(tag).setOnlyAlertOnce(true).setSilent(true).build())
        }
        if (!manager.areNotificationsEnabled() || Build.VERSION.SDK_INT >= 33 && context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        val notification = NotificationCompat.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_follows)
            .setContentTitle(context.getString(R.string.nav_subscriptions))
            .setContentText(context.appQuantityString(R.plurals.follow_updated_subscriptions, records.size, records.size))
            .setGroup(tag).setGroupSummary(true).setOnlyAlertOnce(true)
            .setContentIntent(intent(NotificationRoute(identityId, ""), SUMMARY.toLong())).build()
        manager.notify(tag, SUMMARY, notification)
    }
    private fun intent(route: NotificationRoute, id: Long): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).setAction("follow:${route.identityId}:$id")
            .putExtra(NOTIFICATION_ROUTE, Json.encodeToString(route)).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        return PendingIntent.getActivity(context, id.toInt(), intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }
    companion object { const val CHANNEL = "follow_updates"; const val SUMMARY = -1; const val EVENT_TOKEN = "e1547_follow_event" }
}
