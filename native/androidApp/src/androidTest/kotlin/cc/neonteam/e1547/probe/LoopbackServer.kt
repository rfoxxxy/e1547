package cc.neonteam.e1547.probe

import java.io.Closeable
import java.io.IOException
import java.io.InputStream
import java.io.ByteArrayOutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

internal data class ProbeRequest(val path: String, val headers: Map<String, String>, val method: String = "GET", val body: ByteArray = ByteArray(0))
internal data class ProbeResponse(
    val body: ByteArray,
    val contentType: String = "application/json",
    val status: String = "200 OK",
    val headers: Map<String, String> = emptyMap(),
)

/** Bounded, local-only server: no external service or credentials in platform probes. */
internal class LoopbackServer(private val response: (ProbeRequest) -> ProbeResponse) : Closeable {
    private val socket = ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"))
    private val requests = LinkedBlockingQueue<ProbeRequest>()
    val baseUrl = "http://127.0.0.1:${socket.localPort}"
    private val worker = thread(name = "e1547-probe-http", isDaemon = true) {
        while (!socket.isClosed) {
            try {
                socket.accept().use { client ->
                    client.soTimeout = 5_000
                    val input = client.getInputStream()
                    val firstLine = input.headerLine() ?: return@use
                    val headers = mutableMapOf<String, String>()
                    while (true) {
                        val line = input.headerLine() ?: break
                        if (line.isEmpty()) break
                        val separator = line.indexOf(':')
                        if (separator > 0) headers[line.take(separator).lowercase()] = line.drop(separator + 1).trim()
                    }
                    val body = ByteArray(headers["content-length"]?.toIntOrNull() ?: 0)
                    var offset = 0
                    while (offset < body.size) {
                        val count = input.read(body, offset, body.size - offset)
                        if (count < 0) throw java.io.EOFException()
                        offset += count
                    }
                    val request = ProbeRequest(firstLine.split(' ')[1], headers, firstLine.substringBefore(' '), body)
                    requests.put(request)
                    val reply = response(request)
                    val header = buildString {
                        append("HTTP/1.1 ${reply.status}\r\n")
                        append("Content-Type: ${reply.contentType}\r\n")
                        append("Content-Length: ${reply.body.size}\r\n")
                        append("Connection: close\r\n")
                        reply.headers.forEach { (key, value) -> append("$key: $value\r\n") }
                        append("\r\n")
                    }
                    client.getOutputStream().apply {
                        write(header.toByteArray(Charsets.US_ASCII))
                        write(reply.body)
                        flush()
                    }
                }
            } catch (_: IOException) {
                // Cancellation probes deliberately close the client while a reply is pending.
            }
        }
    }

    fun takeRequest(): ProbeRequest = checkNotNull(requests.poll(10, TimeUnit.SECONDS)) {
        "No loopback request arrived within 10 seconds"
    }

    override fun close() {
        socket.close()
        worker.join(1_000)
    }

    private fun InputStream.headerLine(): String? {
        val bytes = ByteArrayOutputStream()
        while (true) {
            val byte = read()
            if (byte < 0) return if (bytes.size() == 0) null else bytes.toString(Charsets.US_ASCII.name()).removeSuffix("\r")
            if (byte == 10) return bytes.toString(Charsets.US_ASCII.name()).removeSuffix("\r")
            bytes.write(byte)
        }
    }
}
