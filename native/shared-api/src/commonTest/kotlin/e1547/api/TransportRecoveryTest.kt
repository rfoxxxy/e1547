package e1547.api

import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.http.HttpMethod
import io.ktor.http.HttpStatusCode
import kotlinx.coroutines.*
import kotlinx.coroutines.test.runTest
import kotlinx.io.IOException
import kotlin.test.*

class TransportRecoveryTest {
    @Test fun getAndHeadRecoverOneIoFailure() = runTest {
        for (method in listOf(HttpMethod.Get, HttpMethod.Head)) {
            var requests = 0
            val client = ApiClient(HttpClient(MockEngine { request ->
                assertEquals(method, request.method)
                if (++requests == 1) throw IOException("stale connection")
                respond("{}")
            }), "https://api.test", "fixture", coroutineContext)
            try {
                val result = CompletableDeferred<StatusResponse>()
                client.perform("/probe", method, completion = { result.complete(it) },
                    decode = { StatusResponse(statusCode = it.status) }, failed = { StatusResponse(error = it) })
                assertNull(result.await().error)
                assertEquals(2, requests)
            } finally { client.close() }
        }
    }

    @Test fun aSecondIoFailureStopsWithRedactedTransportError() = runTest {
        var requests = 0
        val client = ApiClient(HttpClient(MockEngine { requests++; throw IOException("private transport details") }), "https://api.test", "fixture", coroutineContext)
        try {
            val result = CompletableDeferred<StatusResponse>()
            client.checkStatus { result.complete(it) }
            val error = assertNotNull(result.await().error)
            assertEquals(ApiErrorKind.TRANSPORT, error.kind)
            assertFalse(error.message.contains("private"))
            assertEquals(2, requests)
        } finally { client.close() }
    }

    @Test fun mutationsNeverRepeatAfterIoFailure() = runTest {
        for (method in listOf(HttpMethod.Post, HttpMethod.Put, HttpMethod.Patch, HttpMethod.Delete)) {
            var requests = 0
            val client = ApiClient(HttpClient(MockEngine { requests++; throw IOException("uncertain write") }), "https://api.test", "fixture", coroutineContext)
            try {
                val result = CompletableDeferred<StatusResponse>()
                client.perform("/probe", method, completion = { result.complete(it) },
                    decode = { StatusResponse(statusCode = it.status) }, failed = { StatusResponse(error = it) })
                assertEquals(ApiErrorKind.TRANSPORT, result.await().error?.kind)
                assertEquals(1, requests)
            } finally { client.close() }
        }
    }

    @Test fun httpAndMalformedJsonResponsesNeverRepeat() = runTest {
        for ((status, expected) in listOf(HttpStatusCode.ServiceUnavailable to ApiErrorKind.HTTP, HttpStatusCode.OK to ApiErrorKind.INVALID_RESPONSE)) {
            var requests = 0
            val client = ApiClient(HttpClient(MockEngine { requests++; respond("not JSON", status) }), "https://api.test", "fixture", coroutineContext)
            try {
                val result = CompletableDeferred<PostResponse>()
                client.fetchPost(42) { result.complete(it) }
                assertEquals(expected, result.await().error?.kind)
                assertEquals(1, requests)
            } finally { client.close() }
        }
    }

    @Test fun decoderAndNonIoExceptionsNeverRepeat() = runTest {
        for (decoderFails in listOf(false, true)) {
            var requests = 0
            val client = ApiClient(HttpClient(MockEngine {
                requests++
                if (!decoderFails) throw IllegalStateException("request setup failed")
                respond("{}")
            }), "https://api.test", "fixture", coroutineContext)
            try {
                val result = CompletableDeferred<StatusResponse>()
                client.perform("/probe", completion = { result.complete(it) },
                    decode = { throw IOException("decoder failure is not a transport retry") }, failed = { StatusResponse(error = it) })
                assertEquals(if (decoderFails) ApiErrorKind.INVALID_RESPONSE else ApiErrorKind.TRANSPORT, result.await().error?.kind)
                assertEquals(1, requests)
            } finally { client.close() }
        }
    }

    @Test fun cancellationStopsAReadEvenWhenTheEngineReportsIoFailure() = runTest {
        var requests = 0
        var delivered = 0
        val started = CompletableDeferred<Unit>()
        val client = ApiClient(HttpClient(MockEngine {
            requests++
            started.complete(Unit)
            try { awaitCancellation() } finally { throw IOException("cancelled socket") }
        }), "https://api.test", "fixture", coroutineContext)
        try {
            val result = CompletableDeferred<StatusResponse>()
            val call = client.checkStatus { delivered++; result.complete(it) }
            started.await()
            call.cancel()
            assertEquals(ApiErrorKind.CANCELLED, result.await().error?.kind)
            assertEquals(1, requests)
            assertEquals(1, delivered)
        } finally { client.close() }
    }
}
