package cc.neonteam.e1547

import androidx.work.Configuration
import cc.neonteam.e1547.core.background.*
import javax.inject.Inject
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import android.app.Application
import android.content.Context
import coil3.ImageLoader
import coil3.SingletonImageLoader
import coil3.annotation.ExperimentalCoilApi
import coil3.gif.AnimatedImageDecoder
import coil3.network.cachecontrol.CacheControlCacheStrategy
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import dagger.hilt.android.HiltAndroidApp
import cc.neonteam.e1547.core.media.MediaHttp

@HiltAndroidApp
class E1547Application : Application(), SingletonImageLoader.Factory, Configuration.Provider {
    @Inject lateinit var workers: NativeWorkerFactory
    @Inject lateinit var followScheduler: FollowScheduler
    @Inject lateinit var backup: cc.neonteam.e1547.feature.settings.BackupService
    private val applicationScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    @Inject lateinit var tasks: cc.neonteam.e1547.feature.tasks.TaskRepository
    @Inject lateinit var followNotifications: FollowNotifications
    override val workManagerConfiguration: Configuration
        get() = Configuration.Builder().setWorkerFactory(workers).build()
    override fun onCreate() {
        super.onCreate()
        cc.neonteam.e1547.core.logs.AppLog.initialize(this, BuildConfig.DEBUG)
        applicationScope.launch {
            backup.recover()
            backup.state.map { !it.blocked }.distinctUntilChanged().filter { it }.collect {
                followScheduler.schedule()
                followNotifications.start()
                tasks.start()
            }
        }
    }

    @OptIn(ExperimentalCoilApi::class)
    override fun newImageLoader(context: Context): ImageLoader = ImageLoader.Builder(context)
        .components {
            add(AnimatedImageDecoder.Factory())
            // Coil owns the disk cache; no duplicate OkHttp disk cache.
            add(OkHttpNetworkFetcherFactory(callFactory = { MediaHttp.client }, cacheStrategy = { CacheControlCacheStrategy() }))
        }
        .build()
}
