// Android has no com.sun.net.httpserver. This is the small part of it ink-bridge uses, so
// BridgeServer is the same file on both. One request per connection, 127.0.0.1 only.
package com.sun.net.httpserver

import java.io.BufferedInputStream
import java.io.ByteArrayInputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketException
import java.net.URI
import java.util.TreeMap
import java.util.concurrent.Executor

class Headers {
    private val map = TreeMap<String, String>(String.CASE_INSENSITIVE_ORDER)
    fun getFirst(name: String): String? = map[name]
    fun set(name: String, value: String) {
        // A header value can't carry a line break into the response.
        map[name] = value.replace("\r", "").replace("\n", "")
    }
    internal fun forEach(f: (String, String) -> Unit) = map.forEach { (k, v) -> f(k, v) }
}

fun interface HttpHandler {
    fun handle(exchange: HttpExchange)
}

class HttpExchange internal constructor(
    val requestMethod: String,
    val requestURI: URI,
    val requestHeaders: Headers,
    val requestBody: InputStream,
    private val socket: Socket,
) {
    val responseHeaders = Headers()
    val responseBody: OutputStream = socket.getOutputStream()
    private var sent = false

    fun sendResponseHeaders(status: Int, length: Long) {
        check(!sent) { "headers already sent" }
        sent = true
        val head = StringBuilder("HTTP/1.1 $status ${if (status < 400) "OK" else "Error"}\r\n")
        responseHeaders.forEach { k, v -> head.append("$k: $v\r\n") }
        head.append("Content-Length: ${length.coerceAtLeast(0)}\r\nConnection: close\r\n\r\n")
        responseBody.write(head.toString().toByteArray(Charsets.ISO_8859_1))
    }

    fun close() {
        runCatching { responseBody.flush() }
        runCatching { socket.close() }
    }
}

class HttpServer private constructor(private val listener: ServerSocket) {
    var executor: Executor? = null
    private var handler: HttpHandler? = null

    val address: InetSocketAddress get() = listener.localSocketAddress as InetSocketAddress

    fun createContext(path: String, handler: HttpHandler) {
        require(path == "/") { "only the root context is supported" }
        this.handler = handler
    }

    fun start() {
        Thread({
            while (!listener.isClosed) {
                val socket = try {
                    listener.accept()
                } catch (_: SocketException) {
                    break
                }
                (executor ?: Executor { it.run() }).execute { serve(socket) }
            }
        }, "bridge-accept").apply { isDaemon = true }.start()
    }

    fun stop(delay: Int) {
        runCatching { listener.close() }
        (executor as? java.util.concurrent.ExecutorService)?.shutdown()
    }

    private fun serve(socket: Socket) {
        try {
            socket.soTimeout = 30_000
            socket.tcpNoDelay = true
            val exchange = read(socket) ?: return socket.close()
            handler?.handle(exchange)
            exchange.close()
        } catch (e: Exception) {
            runCatching { socket.close() }
        }
    }

    private fun read(socket: Socket): HttpExchange? {
        val input = BufferedInputStream(socket.getInputStream())
        val request = line(input)?.split(' ') ?: return null
        if (request.size < 3) return null
        val headers = Headers()
        while (true) {
            val l = line(input) ?: return null
            if (l.isEmpty()) break
            val colon = l.indexOf(':')
            if (colon > 0) headers.set(l.substring(0, colon).trim(), l.substring(colon + 1).trim())
        }
        val body = if (headers.getFirst("Transfer-Encoding")?.contains("chunked", true) == true) {
            chunked(input) ?: return null
        } else {
            val n = headers.getFirst("Content-Length")?.toIntOrNull() ?: 0
            if (n < 0 || n > MAX_BODY) return null
            exactly(input, n) ?: return null
        }
        return HttpExchange(request[0], URI(request[1]), headers, ByteArrayInputStream(body), socket)
    }

    private fun chunked(input: InputStream): ByteArray? {
        val out = java.io.ByteArrayOutputStream()
        while (true) {
            val n = line(input)?.substringBefore(';')?.trim()?.toIntOrNull(16) ?: return null
            if (n < 0 || out.size() + n > MAX_BODY) return null
            if (n == 0) {
                while (!line(input).isNullOrEmpty()) { /* trailers */ }
                return out.toByteArray()
            }
            out.write(exactly(input, n) ?: return null)
            line(input)
        }
    }

    private fun exactly(input: InputStream, n: Int): ByteArray? {
        val b = ByteArray(n)
        var got = 0
        while (got < n) {
            val r = input.read(b, got, n - got)
            if (r < 0) return null
            got += r
        }
        return b
    }

    private fun line(input: InputStream): String? {
        val out = java.io.ByteArrayOutputStream()
        while (true) {
            val c = input.read()
            if (c < 0) return if (out.size() == 0) null else out.toString("ISO-8859-1")
            if (c == '\n'.code) return out.toString("ISO-8859-1").trimEnd('\r')
            if (out.size() > 64 * 1024) return null
            out.write(c)
        }
    }

    companion object {
        private const val MAX_BODY = 32 * 1024 * 1024

        fun create(address: InetSocketAddress, backlog: Int): HttpServer =
            HttpServer(ServerSocket(address.port, backlog, address.address))
    }
}
