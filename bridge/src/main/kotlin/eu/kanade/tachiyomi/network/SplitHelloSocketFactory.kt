package eu.kanade.tachiyomi.network

import java.io.FilterOutputStream
import java.io.IOException
import java.io.OutputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketAddress
import java.util.concurrent.Executors
import javax.net.SocketFactory
import kotlin.math.min

/**
 * Sends the first write on every connection (the TLS ClientHello, which carries
 * the site name) as many tiny TCP segments. Filters that read the site name from
 * a single packet then miss it, while the server reassembles the stream normally.
 * Enabled with env INK_BRIDGE_SPLIT_TLS=1. OkHttp layers TLS on top of these
 * sockets, so the handshake goes through [SplitOutputStream].
 *
 * Android's TLS doesn't use a socket's streams: it writes to the connection itself,
 * past anything wrapped around them. There ([relay]), the socket connects to a relay
 * inside this process, and the relay's own connection to the site is the split one.
 */
class SplitHelloSocketFactory(private val relay: Boolean = onAndroid) : SocketFactory() {
    private fun socket(): Socket = if (relay) RelayedSocket() else SplitSocket()

    override fun createSocket(): Socket = socket()

    override fun createSocket(host: String, port: Int): Socket =
        socket().apply { connect(InetSocketAddress(host, port)) }

    override fun createSocket(host: String, port: Int, localHost: InetAddress, localPort: Int): Socket =
        socket().apply {
            bind(InetSocketAddress(localHost, localPort))
            connect(InetSocketAddress(host, port))
        }

    override fun createSocket(host: InetAddress, port: Int): Socket =
        socket().apply { connect(InetSocketAddress(host, port)) }

    override fun createSocket(address: InetAddress, port: Int, localAddress: InetAddress, localPort: Int): Socket =
        socket().apply {
            bind(InetSocketAddress(localAddress, localPort))
            connect(InetSocketAddress(address, port))
        }

    private class SplitSocket : Socket() {
        private var wrapped: OutputStream? = null

        @Synchronized
        override fun getOutputStream(): OutputStream {
            wrapped?.let { return it }
            // Without this the OS would merge the small writes back into one packet.
            tcpNoDelay = true
            return SplitOutputStream(super.getOutputStream()).also { wrapped = it }
        }
    }

    /** Connects to the site through a pair of threads that copy both ways. */
    private class RelayedSocket : Socket() {
        override fun connect(endpoint: SocketAddress) = connect(endpoint, 0)

        override fun connect(endpoint: SocketAddress, timeout: Int) {
            val site = SplitSocket()
            try {
                site.connect(endpoint, timeout)
                val inside = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { door ->
                    door.soTimeout = 5000
                    super.connect(door.localSocketAddress, 5000)
                    // Anything else on the device that found the port first is turned away.
                    var s = door.accept()
                    while (s.port != localPort) {
                        s.close()
                        s = door.accept()
                    }
                    s
                }
                inside.tcpNoDelay = true
                // Closed here: the site's connection goes too. Done there: what's left still gets read.
                copy(inside, site) { site.close(); inside.close() }
                copy(site, inside) { inside.shutdownOutput() }
            } catch (e: Throwable) {
                site.close()
                close()
                throw e
            }
        }

        private fun copy(from: Socket, to: Socket, done: () -> Unit) = copiers.execute {
            try {
                val input = from.getInputStream()
                val output = to.getOutputStream()
                val buffer = ByteArray(16 * 1024)
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    output.write(buffer, 0, n)
                    output.flush()
                }
                done()
            } catch (_: IOException) {
                runCatching { from.close() }
                runCatching { to.close() }
            }
        }
    }

    /**
     * Holds the first TLS record (the ClientHello), rewrites it as many small
     * records, then sends the start of it as separate small TCP segments with a
     * short pause between them. Linux merges back-to-back small writes into one
     * packet even with Nagle off (TCP autocorking), so the pause is what keeps
     * them apart; the small records still hide the site name if they get merged.
     * Anything that isn't TLS just has its first bytes paced the same way.
     */
    private class SplitOutputStream(out: OutputStream) : FilterOutputStream(out) {
        private var done = false
        private val held = java.io.ByteArrayOutputStream()

        override fun write(b: Int) = write(byteArrayOf(b.toByte()), 0, 1)

        @Synchronized
        override fun write(b: ByteArray, off: Int, len: Int) {
            if (done) return out.write(b, off, len)
            held.write(b, off, len)
            val all = held.toByteArray()
            val rewritten = splitHello(all) ?: return // the record is still arriving
            done = true
            held.reset()
            pace(rewritten)
        }

        override fun flush() {
            if (!done && held.size() > 0) {
                // Something flushed before a whole record arrived; send what we have.
                done = true
                pace(held.toByteArray().also { held.reset() })
            }
            out.flush()
        }

        private fun pace(data: ByteArray) {
            var i = 0
            var piece = 1 // one byte first, then [PIECE]-byte pieces
            while (i < data.size && i < PACED_BYTES) {
                val n = min(piece, data.size - i)
                out.write(data, i, n)
                out.flush()
                i += n
                piece = PIECE
                if (i < data.size && i < PACED_BYTES) Thread.sleep(1)
            }
            if (i < data.size) out.write(data, i, data.size - i)
            out.flush()
        }
    }

    companion object {
        private val onAndroid = System.getProperty("java.vm.name") == "Dalvik"

        private val copiers = Executors.newCachedThreadPool { r -> Thread(r, "split-relay").apply { isDaemon = true } }

        // The site name sits in the first few hundred bytes of the hello.
        const val PACED_BYTES = 1024
        const val PIECE = 64
        const val RECORD = 32

        /**
         * Rewrites the first TLS record in [b] as records of at most [RECORD] bytes.
         * Null while the record is still arriving; [b] unchanged when it isn't TLS.
         */
        fun splitHello(b: ByteArray): ByteArray? {
            if (b.isEmpty()) return null
            if (b[0] != 0x16.toByte()) return b
            if (b.size < 5) return null
            val len = ((b[3].toInt() and 0xff) shl 8) or (b[4].toInt() and 0xff)
            if (b[1] != 3.toByte() || len == 0 || len > 16384) return b
            if (b.size < 5 + len) return null
            val out = java.io.ByteArrayOutputStream(b.size + (len / RECORD + 1) * 5)
            var i = 0
            while (i < len) {
                val n = min(RECORD, len - i)
                out.write(byteArrayOf(0x16, b[1], b[2], (n shr 8).toByte(), (n and 0xff).toByte()))
                out.write(b, 5 + i, n)
                i += n
            }
            out.write(b, 5 + len, b.size - 5 - len)
            return out.toByteArray()
        }
    }
}
