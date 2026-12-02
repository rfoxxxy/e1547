package cc.neonteam.e1547.core.storage

import android.content.Context
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.qualifiers.ApplicationContext
import dagger.hilt.components.SingletonComponent
import javax.inject.Singleton

@Module
@InstallIn(SingletonComponent::class)
object StorageModule {
    @Provides @Singleton fun database(@ApplicationContext context: Context): AppDatabase = AppDatabase.open(context)
    @Provides fun identities(database: AppDatabase): IdentityDao = database.identities()
    @Provides fun savedExpressions(database: AppDatabase): SavedExpressionDao = database.savedExpressions()
}
