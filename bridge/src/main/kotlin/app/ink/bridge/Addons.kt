package app.ink.bridge

import app.ink.bridge.compat.AndroidHost
import app.ink.bridge.spi.AddonException
import app.ink.bridge.spi.AddonHost
import app.ink.bridge.spi.BridgeAddon
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.io.File
import java.util.ServiceLoader

/**
 * Loads the separately distributed add-ons (see [BridgeAddon]) and routes calls to them.
 * The bridge itself never links against an add-on's classes; it only knows this interface.
 */
object Addons {
    private val loaded = mutableListOf<BridgeAddon>()

    val all: List<BridgeAddon> get() = loaded

    /** Looks in `<bridge jar dir>/addons`, `<data dir>/addons` and INK_BRIDGE_ADDONS (jars or dirs, path-separated). */
    fun load(dataDir: File) {
        loaded.clear()
        val places = mutableListOf<File>()
        places += CodeLoader.addonDirs()
        places += File(dataDir, "addons")
        BridgeEnv["INK_BRIDGE_ADDONS"]?.split(File.pathSeparatorChar)?.filter { it.isNotBlank() }?.forEach { places += File(it) }

        val jars = places.flatMap { p ->
            when {
                p.isFile && p.name.endsWith(".jar") -> listOf(p)
                p.isDirectory -> p.listFiles { f -> f.isFile && f.name.endsWith(".jar") }?.sortedBy { it.name } ?: emptyList()
                else -> emptyList()
            }
        }.map { it.canonicalFile }.distinct()

        for (jar in jars) {
            try {
                val loader = CodeLoader.open(jar, Addons::class.java.classLoader!!, ::sharedWithAddons)
                for (addon in ServiceLoader.load(BridgeAddon::class.java, loader)) {
                    if (loaded.any { it.id == addon.id }) {
                        System.err.println("[ink-bridge] add-on ${addon.id} from $jar is already loaded; skipped")
                        continue
                    }
                    val dir = File(dataDir, "addon-${addon.id}").apply { mkdirs() }
                    addon.start(Host(dir))
                    loaded += addon
                    System.err.println("[ink-bridge] add-on ${addon.name} ${addon.version} loaded from $jar")
                }
            } catch (t: Throwable) {
                System.err.println("[ink-bridge] add-on $jar failed to load: ${describeLoadError(rootCause(t))}")
                if (BridgeEnv["INK_BRIDGE_VERBOSE"] != null) t.printStackTrace()
            }
        }
    }

    fun byType(type: String): BridgeAddon? = loaded.firstOrNull { it.id == type }

    fun forSource(id: Long): BridgeAddon? = loaded.firstOrNull { runCatching { it.hasSource(id) }.getOrDefault(false) }

    /** Every add-on's installed extensions, for `GET /extensions`. A failing add-on adds none. */
    fun extensionsJson(): List<JsonElement> = loaded.flatMap { a ->
        try {
            (Json.parseToJsonElement(a.extensions()) as? JsonArray)?.toList() ?: emptyList()
        } catch (t: Throwable) {
            System.err.println("[ink-bridge] add-on ${a.id} could not list extensions: $t")
            emptyList()
        }
    }

    fun healthJson(): JsonArray = JsonArray(
        loaded.map { a ->
            buildJsonObject {
                put("id", a.id)
                put("name", a.name)
                put("version", a.version)
            }
        },
    )

    /** Runs an add-on call, turning its errors into [BridgeError]s and its text into JSON. */
    fun call(f: () -> String): JsonElement {
        val text = try {
            f()
        } catch (e: AddonException) {
            throw BridgeError(e.status, e.kind, e.message ?: "Add-on error")
        }
        return Json.parseToJsonElement(text)
    }

    private class Host(override val dataDir: File) : AddonHost {
        override val context: Any get() = AndroidHost.application()
        override val userAgent: String? get() = BridgeEnv["INK_BRIDGE_USER_AGENT"]
        override fun log(message: String) = System.err.println("[ink-bridge] $message")

        override fun openCode(code: File, parent: ClassLoader): ClassLoader = CodeLoader.open(code, parent) { true }

        override fun dexToJar(input: File, output: File) {
            try {
                CodeLoader.prepare(input, output)
            } catch (e: Exception) {
                output.delete()
                throw AddonException(500, "internal", "dex2jar could not convert ${input.name}: ${e.message}", e)
            }
            if (!output.isFile) throw AddonException(500, "internal", "dex2jar produced no output for ${input.name}")
        }
    }
}

/**
 * An add-on's own classes and libraries come first; only the JDK, Kotlin's standard library,
 * the add-on interface and the Android compatibility layer are shared with the bridge.
 */
private val SHARED_WITH_ADDONS = listOf(
    "java.", "javax.", "jdk.", "sun.", "com.sun.", "org.w3c.", "org.xml.",
    "kotlin.", "app.ink.bridge.spi.", "app.ink.bridge.compat.", "android.", "androidx.preference.",
)

private fun sharedWithAddons(name: String) = SHARED_WITH_ADDONS.any { name.startsWith(it) } &&
    // kotlin-reflect lives in kotlin.reflect.jvm.internal; an add-on may bundle it.
    !name.startsWith("kotlin.reflect.jvm.internal.")
