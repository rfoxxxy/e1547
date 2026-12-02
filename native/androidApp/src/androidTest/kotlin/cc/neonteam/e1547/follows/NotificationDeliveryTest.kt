package cc.neonteam.e1547.follows

import cc.neonteam.e1547.core.api.awaitPost
import coil3.request.allowHardware
import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.core.app.NotificationCompat
import androidx.test.core.app.ApplicationProvider
import cc.neonteam.e1547.R
import cc.neonteam.e1547.core.background.FollowNotifications
import cc.neonteam.e1547.core.identity.*
import cc.neonteam.e1547.core.storage.*
import cc.neonteam.e1547.probe.*
import java.util.UUID
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test

class NotificationDeliveryTest {
    @Test fun englishFallbackNotificationUsesEnglishGrammarForTwentyOnePosts(): Unit = runBlocking {
        fixture { context, db, delivery, id ->
            assertTrue(Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)
            val old = requireNotNull(db.savedExpressions().find(id, "cat"))
            db.savedExpressions().commit(old, old.copy(latest = 31, unseen = 21))
            delivery.drain()
            val manager = context.getSystemService(NotificationManager::class.java)
            val posted = manager.activeNotifications.single { it.tag == "follow:$id" }.notification
            assertEquals(String.format(context.resources.configuration.locales[0], "%d new posts", 21), posted.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString())
        }
    }

    private suspend fun fixture(response: (ProbeRequest) -> ProbeResponse = { ProbeResponse("{}".toByteArray(), status = "404 Not Found") }, block: suspend (Context, AppDatabase, FollowNotifications, String) -> Unit) {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val id = "notification-${UUID.randomUUID()}"
        val db = AppDatabase.open(context, "$id.db")
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(FollowNotifications.CHANNEL, "Subscription updates", NotificationManager.IMPORTANCE_DEFAULT))
        LoopbackServer(response).use { server ->
            try {
                val vault = SecretVault()
                db.identities().create(IdentityRecord(id, server.baseUrl, "reader", vault.seal(id, IdentitySecrets(apiKey = "test-key"))), AccountPreferences(id))
                db.savedExpressions().save(SavedExpressionRecord(identityId = id, expression = "cat", type = SavedExpressionType.NOTIFY, latest = 10))
                block(context, db, FollowNotifications(context, db, IdentityRepository(db.identities(), vault, GlobalPreferences(context))), id)
            } finally {
                manager.activeNotifications.filter { it.tag == "follow:$id" }.forEach { manager.cancel(it.tag, it.id) }
                db.close(); context.deleteDatabase("$id.db")
            }
        }
    }
    @Test fun osReceiptPreventsReplayAndUncertainRetryIsQuietAndOwnerBound(): Unit = runBlocking {
        fixture { context, db, delivery, id ->
            assertTrue(Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)
            val dao = db.savedExpressions(); val events = db.followNotifications()
            val original = requireNotNull(dao.find(id, "cat"))
            dao.commit(original, original.copy(latest = 11, unseen = 1))
            val event = events.pending().single()
            assertEquals("reader", event.ownerUsername)
            events.attempt(event.followId, event.token)
            val manager = context.getSystemService(NotificationManager::class.java)
            manager.notify("follow:$id", event.followId.toInt(), NotificationCompat.Builder(context, FollowNotifications.CHANNEL)
                .setSmallIcon(R.drawable.ic_follows).setContentTitle("Receipt fixture").setSilent(true)
                .addExtras(Bundle().apply { putString(FollowNotifications.EVENT_TOKEN, event.token); putBoolean("original_receipt", true) }).build())
            withTimeout(5_000) { while (manager.activeNotifications.none { it.tag == "follow:$id" }) delay(10) }
            delivery.drain()
            assertTrue(events.pending().isEmpty())
            assertTrue(manager.activeNotifications.single { it.tag == "follow:$id" }.notification.extras.getBoolean("original_receipt"))
            manager.cancel("follow:$id", event.followId.toInt())
            val next = requireNotNull(dao.find(id, "cat"))
            dao.commit(next, next.copy(latest = 12, unseen = 2))
            val uncertain = events.pending().single()
            events.attempt(uncertain.followId, uncertain.token)
            delivery.drain()
            val posted = manager.activeNotifications.single { it.tag == "follow:$id" }.notification
            assertTrue(posted.flags and Notification.FLAG_ONLY_ALERT_ONCE != 0)
            assertEquals(uncertain.token, posted.extras.getString(FollowNotifications.EVENT_TOKEN))
            assertTrue(events.pending().isEmpty())
            val third = requireNotNull(dao.find(id, "cat"))
            dao.commit(third, third.copy(latest = 13, unseen = 3))
            val identity = requireNotNull(db.identities().identity(id))
            db.identities().updateIdentity(identity.copy(username = "other", revision = identity.revision + 1))
            delivery.drain()
            assertTrue(events.pending().isEmpty())
            assertTrue(manager.activeNotifications.none { it.tag == "follow:$id" })
            assertEquals(3, dao.find(id, "cat")?.unseen)
        }
    }
    @Test fun summaryAppearsAboveThreeActiveChildrenAndReadRemovesIt(): Unit = runBlocking {
        fixture { context, db, delivery, id ->
            assertTrue(Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)
            for (i in 1..4) {
                db.savedExpressions().save(SavedExpressionRecord(identityId = id, expression = "tag$i", type = SavedExpressionType.NOTIFY, latest = 10))
                val old = requireNotNull(db.savedExpressions().find(id, "tag$i"))
                db.savedExpressions().commit(old, old.copy(latest = 11, unseen = 1))
            }
            delivery.drain()
            val manager = context.getSystemService(NotificationManager::class.java)
            try { withTimeout(5_000) { while (manager.activeNotifications.count { it.tag == "follow:$id" } != 5) delay(10) } } catch (error: TimeoutCancellationException) { throw AssertionError("Expected four children and summary; active IDs=" + manager.activeNotifications.filter { it.tag == "follow:$id" }.map { it.id }, error) }
            assertTrue(manager.activeNotifications.any { it.tag == "follow:$id" && it.id == FollowNotifications.SUMMARY })
            cc.neonteam.e1547.feature.follows.FollowRepository(db).read(id, "tag1")
            delivery.drain()
            try { withTimeout(5_000) { while (manager.activeNotifications.count { it.tag == "follow:$id" } != 3) delay(10) } } catch (error: TimeoutCancellationException) { throw AssertionError("Expected three children after mark-read; active IDs=" + manager.activeNotifications.filter { it.tag == "follow:$id" }.map { it.id }, error) }
            assertFalse(manager.activeNotifications.any { it.tag == "follow:$id" && it.id == FollowNotifications.SUMMARY })
        }
    }

    @Test fun animatedPreviewBecomesANativeIconAndNewBlacklistRemovesIt(): Unit = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val gif = context.assets.open("media/sample.gif").use { it.readBytes() }
        val paths = java.util.concurrent.CopyOnWriteArrayList<String>()
        fixture(response = { request ->
            paths.add(request.path)
            if (request.path == "/preview.gif") ProbeResponse(gif, "image/gif")
            else {
                val postId = request.path.substringAfter("/posts/").substringBefore('.').toLong()
                val url = "http://${request.headers["host"]}/preview.gif"
                ProbeResponse("""{"post":{"id":$postId,"files":{"meta":{"ext":"gif","size":32,"has_sample":false},"original":{"url":null,"width":640,"height":480},"preview":{"jpg":"$url"}},"tags":{"general":["cat"]},"rating":"s","stats":{"score":{"total":20},"fav_count":0},"uploader_id":1,"pools":[],"flags":{"deleted":false}}}""".toByteArray())
            }
        }) { _, db, delivery, id ->
            assertTrue(Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)
            val dao = db.savedExpressions(); val before = requireNotNull(dao.find(id, "cat"))
            dao.commit(before, before.copy(latest = 11, unseen = 1))
            delivery.drain()
            val manager = context.getSystemService(NotificationManager::class.java)
            withTimeout(5_000) { while (manager.activeNotifications.none { it.tag == "follow:$id" }) delay(10) }
            val icon = manager.activeNotifications.single { it.tag == "follow:$id" }.notification.getLargeIcon()
            if (icon == null) {
                val identity = db.identities().summaries().single()
                val config = cc.neonteam.e1547.core.api.ApiSessionProvider.config(identity.host, identity.username, IdentitySecrets(apiKey = "test-key"))
                val client = e1547.api.ApiClient(config)
                try {
                    val response = client.awaitPost(11)
                    val loaded = coil3.SingletonImageLoader.get(context).execute(cc.neonteam.e1547.core.media.imageRequest(context,
                        cc.neonteam.e1547.core.api.NativeSession(0, identity, client, config), response.post?.previewUrl, 256).newBuilder().allowHardware(false).build())
                    throw AssertionError("Missing icon; paths=$paths; API=${response.error?.kind}; preview=${response.post?.previewUrl != null}; image=${loaded::class.simpleName}; error=${(loaded as? coil3.request.ErrorResult)?.throwable?.javaClass?.simpleName}")
                } finally { client.close() }
            }
            assertNotNull(icon)
            db.identities().updatePreferences(requireNotNull(db.identities().preferences(id)).copy(blacklist = "cat"))
            val next = requireNotNull(dao.find(id, "cat")); dao.commit(next, next.copy(latest = 12, unseen = 2))
            delivery.drain()
            withTimeout(5_000) { while (manager.activeNotifications.single { it.tag == "follow:$id" }.notification.getLargeIcon() != null) delay(10) }
            assertNull(manager.activeNotifications.single { it.tag == "follow:$id" }.notification.getLargeIcon())
        }
    }

    @androidx.test.filters.SdkSuppress(minSdkVersion = 33)
    @Test fun deniedPermissionKeepsCountersWithoutADeferredAlertBacklog(): Unit = runBlocking {
        fixture { context, db, delivery, id ->
            assertTrue(Build.VERSION.SDK_INT >= 33)
            assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS))
            val previous = requireNotNull(db.savedExpressions().find(id, "cat"))
            db.savedExpressions().commit(previous, previous.copy(latest = 11, unseen = 1))
            delivery.drain()
            assertTrue(db.followNotifications().pending().isEmpty())
            assertEquals(11L, db.savedExpressions().find(id, "cat")?.latest)
            assertEquals(1, db.savedExpressions().find(id, "cat")?.unseen)
            assertTrue(context.getSystemService(NotificationManager::class.java).activeNotifications.none { it.tag == "follow:$id" })
        }
    }
}
