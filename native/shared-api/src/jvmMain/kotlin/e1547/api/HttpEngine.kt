package e1547.api

import io.ktor.client.HttpClient
import io.ktor.client.engine.cio.CIO

internal actual fun platformHttpClient(): HttpClient = HttpClient(CIO) { configureApiClient() }
