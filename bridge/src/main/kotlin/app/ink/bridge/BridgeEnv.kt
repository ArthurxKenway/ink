package app.ink.bridge

import java.util.concurrent.ConcurrentHashMap

/**
 * The bridge's INK_BRIDGE_* options. The desktop app passes them as environment variables
 * of the bridge's own process; on Android the bridge runs inside Ink, which sets them here.
 */
object BridgeEnv {
    private val set = ConcurrentHashMap<String, String>()

    operator fun get(name: String): String? = set[name] ?: System.getenv(name)

    operator fun set(name: String, value: String?) {
        if (value == null) set.remove(name) else set[name] = value
    }
}
