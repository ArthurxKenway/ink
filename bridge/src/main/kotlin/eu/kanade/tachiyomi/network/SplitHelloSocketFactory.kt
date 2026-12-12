package eu.kanade.tachiyomi.network

import java.io.FilterOutputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import javax.net.SocketFactory
import kotlin.math.min

/**
 * Sends the first write on every connection (the TLS ClientHello, which carries
 * the site name) as many tiny TCP segments. Filters that read the site name from
 * a single packet then miss it, while the server reassembles the stream normally.
 * Enabled with env INK_BRIDGE_SPLIT_TLS=1. OkHttp layers TLS on top of these
 * sockets, so the handshake goes through [SplitOutputStream].
 */
class SplitHelloSocketFactory(private val chunk: Int = 8) : SocketFactory() {
    override fun createSocket(): Socket = SplitSocket(chunk)

    override fun createSocket(host: String, port: Int): Socket =
        SplitSocket(chunk).apply { connect(InetSocketAddress(host, port)) }

    override fun createSocket(host: String, port: Int, localHost: InetAddress, localPort: Int): Socket =
        SplitSocket(chunk).apply {
            bind(InetSocketAddress(localHost, localPort))
            connect(InetSocketAddress(host, port))
        }

    override fun createSocket(host: InetAddress, port: Int): Socket =
        SplitSocket(chunk).apply { connect(InetSocketAddress(host, port)) }

    override fun createSocket(address: InetAddress, port: Int, localAddress: InetAddress, localPort: Int): Socket =
        SplitSocket(chunk).apply {
            bind(InetSocketAddress(localAddress, localPort))
            connect(InetSocketAddress(address, port))
        }

    private class SplitSocket(private val chunk: Int) : Socket() {
        private var wrapped: OutputStream? = null

        @Synchronized
        override fun getOutputStream(): OutputStream {
            wrapped?.let { return it }
            // Without this the OS would merge the small writes back into one packet.
            tcpNoDelay = true
            return SplitOutputStream(super.getOutputStream(), chunk).also { wrapped = it }
        }
    }

    /** Splits the first [SPLIT_BYTES] bytes, however they are written; the rest passes through. */
    private class SplitOutputStream(out: OutputStream, private val chunk: Int) : FilterOutputStream(out) {
        private var toSplit = SPLIT_BYTES

        override fun write(b: Int) {
            out.write(b)
            if (toSplit > 0) {
                out.flush()
                toSplit--
            }
        }

        override fun write(b: ByteArray, off: Int, len: Int) {
            var i = 0
            while (i < len && toSplit > 0) {
                val n = min(min(chunk, len - i), toSplit)
                out.write(b, off + i, n)
                out.flush()
                i += n
                toSplit -= n
            }
            if (i < len) out.write(b, off + i, len - i)
        }
    }

    private companion object {
        // A ClientHello is usually 500 to 1,800 bytes; the site name sits well inside this.
        const val SPLIT_BYTES = 2048
    }
}
