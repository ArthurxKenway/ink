package app.ink.bridge

import android.app.Application
import app.ink.bridge.compat.AndroidHost
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.OutputStream
import java.io.PrintStream

/**
 * Runs ink-bridge inside the app. Ink talks to it over 127.0.0.1 with a token, exactly as it
 * talks to the separate process on a computer.
 */
object InkBridge {
    private var server: BridgeServer? = null

    /** Gets the bridge's log lines, for Settings. */
    @Volatile
    var onLog: ((String) -> Unit)? = null

    /** Blocks while it loads the installed extensions; call it off the main thread. */
    @Synchronized
    fun start(app: Application, dataDir: File, token: String, doh: String?, splitTls: Boolean): String {
        stop()
        captureLog()
        dataDir.mkdirs()
        BridgeEnv["INK_BRIDGE_DOH"] = doh
        BridgeEnv["INK_BRIDGE_SPLIT_TLS"] = if (splitTls) "1" else null
        AndroidHost.init(app, dataDir)
        val (s, url) = bootBridge(dataDir, token, 0)
        server = s
        return url
    }

    @Synchronized
    fun stop() {
        server?.stop()
        server = null
    }

    private var capturing = false

    /** The bridge writes its log to stderr, which Android sends to logcat; Ink gets a copy. */
    private fun captureLog() {
        if (capturing) return
        capturing = true
        val logcat = System.err
        System.setErr(
            PrintStream(
                object : OutputStream() {
                    private val line = ByteArrayOutputStream()

                    @Synchronized
                    override fun write(b: Int) {
                        logcat.write(b)
                        if (b == '\n'.code) {
                            onLog?.invoke(line.toString("UTF-8").trimEnd())
                            line.reset()
                        } else {
                            line.write(b)
                        }
                    }
                },
                true,
            ),
        )
    }
}
