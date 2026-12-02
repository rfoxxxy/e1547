package cc.neonteam.e1547.core.background

import android.content.Context
import androidx.work.*
import cc.neonteam.e1547.feature.follows.FollowSync
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject
import javax.inject.Singleton
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException

class FollowWorker(context: Context, parameters: WorkerParameters, private val sync: FollowSync,
    private val notifications: FollowNotifications) : CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result = try {
        sync.all()
        notifications.drain()
        Result.success()
    } catch (error: Exception) {
        if (error is CancellationException) throw error
        Result.retry()
    }
}

@Singleton
class NativeWorkerFactory @Inject constructor(private val sync: FollowSync, private val notifications: FollowNotifications, private val tasks: cc.neonteam.e1547.feature.tasks.TaskRunner) : WorkerFactory() {
    override fun createWorker(appContext: Context, workerClassName: String, workerParameters: WorkerParameters): ListenableWorker? =
        when (workerClassName) {
            FollowWorker::class.java.name -> FollowWorker(appContext, workerParameters, sync, notifications)
            cc.neonteam.e1547.feature.tasks.TaskWorker::class.java.name -> cc.neonteam.e1547.feature.tasks.TaskWorker(appContext, workerParameters, tasks)
            else -> null
        }
}

@Singleton
class FollowScheduler @Inject constructor(@ApplicationContext private val context: Context) {
    fun schedule() {
        val work = PeriodicWorkRequestBuilder<FollowWorker>(1, TimeUnit.HOURS)
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS).build()
        WorkManager.getInstance(context).enqueueUniquePeriodicWork("follow_refresh", ExistingPeriodicWorkPolicy.KEEP, work)
    }
}
