package cc.neonteam.e1547.feature.tasks

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import androidx.core.app.NotificationCompat
import androidx.work.*
import cc.neonteam.e1547.MainActivity
import cc.neonteam.e1547.R
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject
import javax.inject.Singleton

class TaskWorker(context: Context, parameters: WorkerParameters, private val runner: TaskRunner) : CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result {
        if (runner.hasWork()) setForeground(getForegroundInfo())
        runner.drain()
        return Result.success()
    }
    override suspend fun getForegroundInfo(): ForegroundInfo {
        val manager = applicationContext.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(CHANNEL, applicationContext.getString(R.string.tasks_channel), NotificationManager.IMPORTANCE_LOW))
        val intent = PendingIntent.getActivity(applicationContext, 1548, Intent(applicationContext, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val notification = NotificationCompat.Builder(applicationContext, CHANNEL).setSmallIcon(R.drawable.ic_download)
            .setContentTitle(applicationContext.getString(R.string.tasks_running)).setContentIntent(intent).setOngoing(true).setOnlyAlertOnce(true).setSilent(true).build()
        return ForegroundInfo(1548, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
    }
    companion object { private const val CHANNEL = "tasks" }
}

@Singleton
class TaskScheduler @Inject constructor(@ApplicationContext private val context: Context) {
    fun enqueue() {
        val request = OneTimeWorkRequestBuilder<TaskWorker>().setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()).build()
        // APPEND_OR_REPLACE closes the enqueue-versus-final-empty-claim race without concurrent drains.
        WorkManager.getInstance(context).enqueueUniqueWork("durable_tasks", ExistingWorkPolicy.APPEND_OR_REPLACE, request)
    }
}
