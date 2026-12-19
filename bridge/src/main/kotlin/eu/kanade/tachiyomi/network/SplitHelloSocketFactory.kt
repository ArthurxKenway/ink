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

    /**
     * Holds the first TLS record (the ClientHello), rewrites it as many small
     * records, then sends the start of it as separate small TCP segments with a
     * short pause between them. Linux merges back-to-back small writes into one
     * packet even with Nagle off (TCP autocorking), so the pause is what keeps
     * them apart; the small records still hide the site name if they get merged.
     * Anything that isn't TLS just has its first bytes paced the same way.
     */
    private class SplitOutputStream(out: OutputStream, private val chunk: Int) : FilterOutputStream(out) {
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
