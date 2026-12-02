package e1547.api

import io.ktor.client.HttpClient
import io.ktor.client.engine.okhttp.OkHttp

internal actual fun platformHttpClient(): HttpClient = HttpClient(OkHttp) {
    configureApiClient()
    // Native mutation queues reconcile uncertain outcomes; transport must not replay a write.
    engine { config { retryOnConnectionFailure(false) } }
}
