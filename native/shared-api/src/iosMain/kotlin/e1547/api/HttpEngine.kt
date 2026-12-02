package e1547.api

import io.ktor.client.HttpClient
import io.ktor.client.engine.darwin.Darwin

internal actual fun platformHttpClient(): HttpClient = HttpClient(Darwin) {
    configureApiClient()
    engine {
        configureSession {
            setHTTPShouldSetCookies(false)
            setHTTPCookieStorage(null)
            setURLCredentialStorage(null)
            setURLCache(null)
        }
    }
}
