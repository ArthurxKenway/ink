package app.ink.bridge.spi

import java.io.File

/**
 * A separately distributed add-on that brings its own kind of extensions to ink-bridge.
 *
 * Add-ons are jars found in `<bridge jar dir>/addons/` and `<data dir>/addons/` (and in
 * the paths listed in `INK_BRIDGE_ADDONS`), declared with
 * `META-INF/services/app.ink.bridge.spi.BridgeAddon`. Each gets its own class loader, which
 * shares only the JDK, the Kotlin standard library, this package and the bridge's Android
 * compatibility classes. That is why everything crossing this interface is a plain Java type,
 * and JSON travels as text: an add-on may bundle its own versions of everything else.
 *
 * JSON shapes are those of the bridge API (docs/ANIYOMI_BRIDGE.md): an add-on's extensions
 * look like Aniyomi ones in `GET /extensions`, and its sources answer `/sources/{id}/{op}`.
 */
interface BridgeAddon {
    /** Short id, also the `type` an install request names (for example "cloudstream"). */
    val id: String
    val name: String
    val version: String

    /** Called once, before any other call. */
    fun start(host: AddonHost)

    /** Installed extensions, as a JSON array of Extension objects. */
    fun extensions(): String

    /** Installs from a JSON body (the `POST /extensions/install` body); returns the Extension JSON. */
    fun install(body: String): String

    /** Removes an installed extension; false when the add-on doesn't have it. */
    fun uninstall(pkg: String): Boolean

    /** Whether one of this add-on's sources has this id. */
    fun hasSource(id: Long): Boolean

    /** One `/sources/{id}/{op}` call. [body] is the request JSON, or null for GET. Returns JSON. */
    fun sourceCall(id: Long, method: String, op: String, query: Map<String, String>, body: String?): String
}

/** What the bridge gives an add-on. */
interface AddonHost {
    /** A directory of the add-on's own, under the bridge's data dir. */
    val dataDir: File

    /** The bridge's `android.content.Context` (its Application). */
    val context: Any

    /** The User-Agent the bridge uses, if one was set with INK_BRIDGE_USER_AGENT. */
    val userAgent: String?

    /**
     * Makes the Dalvik dex files in [input] (an APK or any zip with classes*.dex) loadable with
     * [openCode]: a JVM jar on the desktop, the same code in a read-only file on Android.
     */
    fun dexToJar(input: File, output: File)

    /** A class loader for a file [dexToJar] made, on top of [parent] (whose classes come first). */
    fun openCode(code: File, parent: ClassLoader): ClassLoader

    fun log(message: String)
}

/** Throw this from an add-on to answer with a given status and `kind` (network, cloudflare, parse, notfound, internal). */
class AddonException(val status: Int, val kind: String, message: String, cause: Throwable? = null) :
    RuntimeException(message, cause)
