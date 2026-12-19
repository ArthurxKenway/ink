// Part of ink-cloudstream, GPL-3.0-or-later (see LICENSE). Written for ink-cloudstream.
package app.ink.cloudstream

import app.ink.bridge.spi.AddonException
import app.ink.bridge.spi.AddonHost
import app.ink.bridge.spi.BridgeAddon
import com.lagradost.cloudstream3.APIHolder
import com.lagradost.cloudstream3.MainAPI
import com.lagradost.cloudstream3.plugins.BasePlugin
import com.lagradost.cloudstream3.plugins.Plugin
import com.lagradost.cloudstream3.utils.extractorApis
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import java.io.File
import java.net.URI
import java.net.URLClassLoader
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.security.MessageDigest
import java.time.Duration
import java.util.concurrent.ConcurrentHashMap
import java.util.zip.ZipFile

/** What ink-cloudstream records about an installed plugin (plugins/<internalName>/plugin.json). */
data class PluginMeta(
    val internalName: String,
    val name: String,
    val version: Int,
    val pluginClassName: String,
    val url: String,
    val iconUrl: String?,
    val nsfw: Boolean,
    val jar: String,
) {
    fun toJson() = buildJsonObject {
        put("internalName", internalName)
        put("name", name)
        put("version", version)
        put("pluginClassName", pluginClassName)
        put("url", url)
        put("iconUrl", iconUrl)
        put("nsfw", nsfw)
        put("jar", jar)
    }

    companion object {
        fun fromJson(o: JsonObject) = PluginMeta(
            internalName = o.str("internalName")!!,
            name = o.str("name") ?: o.str("internalName")!!,
            version = (o["version"] as? JsonPrimitive)?.intOrNull ?: 0,
            pluginClassName = o.str("pluginClassName")!!,
            url = o.str("url") ?: "",
            iconUrl = o.str("iconUrl"),
            nsfw = (o["nsfw"] as? JsonPrimitive)?.contentOrNull == "true",
            jar = o.str("jar")!!,
        )
    }
}

class LoadedPlugin(
    val meta: PluginMeta,
    val loader: URLClassLoader?,
    val plugin: BasePlugin?,
    val apis: List<Pair<Long, MainAPI>>,
    val error: String? = null,
)

class CloudstreamAddon : BridgeAddon {
    override val id = "cloudstream"
    override val name = "Cloudstream plugins"
    override val version = "0.1.0"

    private lateinit var host: AddonHost
    private lateinit var root: File
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val installed = ConcurrentHashMap<String, LoadedPlugin>()
    private val sources = ConcurrentHashMap<Long, MainAPI>()
    private val installLock = Any()
    private val http = HttpClient.newBuilder()
        .followRedirects(HttpClient.Redirect.NORMAL)
        .connectTimeout(Duration.ofSeconds(30))
        .build()
    private lateinit var calls: SourceCalls

    override fun start(host: AddonHost) {
        this.host = host
        root = File(host.dataDir, "plugins").apply { mkdirs() }
        Network.setUp(host.userAgent)
        calls = SourceCalls(host)
        root.listFiles { f -> f.isDirectory }?.forEach { dir ->
            if (File(dir, ".deleted").exists()) {
                dir.deleteRecursively()
                return@forEach
            }
            val metaFile = File(dir, "plugin.json")
            if (!metaFile.isFile) return@forEach
            val meta = try {
                PluginMeta.fromJson(json.parseToJsonElement(metaFile.readText()).jsonObject)
            } catch (e: Exception) {
                host.log("cloudstream: bad metadata in $metaFile: $e")
                return@forEach
            }
            dir.listFiles { f -> f.name.endsWith(".jar") && f.name != meta.jar }?.forEach { it.delete() }
            register(load(dir, meta))
        }
        host.log("cloudstream: loaded ${installed.size} plugin(s), ${sources.size} source(s)")
    }

    override fun extensions(): String =
        JsonArray(installed.values.sortedBy { it.meta.name.lowercase() }.map { it.toJson() }).toString()

    override fun install(body: String): String = synchronized(installLock) {
        val b = json.parseToJsonElement(body).jsonObject
        val url = b.str("apkUrl") ?: b.str("url") ?: throw AddonException(400, "internal", "apkUrl (the .cs3 file) is required")
        val wanted = b.str("pkg")?.removePrefix(PKG_PREFIX)
        val tmp = File(root, ".tmp").apply { mkdirs() }
        val cs3 = File.createTempFile("plugin", ".cs3", tmp)
        try {
            download(url, cs3)
            val manifest = readManifest(cs3)
            val internalName = wanted?.takeIf { it.isNotBlank() } ?: manifest.name
            if (!internalName.matches(Regex("[A-Za-z0-9._-]+"))) throw AddonException(400, "parse", "Bad plugin name $internalName")
            val dir = File(root, internalName).apply { mkdirs() }
            File(dir, ".deleted").delete()
            val digest = MessageDigest.getInstance("SHA-256").digest(cs3.readBytes()).take(4).joinToString("") { "%02x".format(it) }
            val jarName = "${manifest.version}-$digest-${System.currentTimeMillis()}.jar"
            val jar = File(dir, jarName)
            host.dexToJar(cs3, jar)
            cs3.copyTo(File(dir, "plugin.cs3"), overwrite = true)
            val meta = PluginMeta(
                internalName = internalName,
                name = b.str("name") ?: manifest.name,
                version = manifest.version,
                pluginClassName = manifest.pluginClassName,
                url = url,
                iconUrl = b.str("iconUrl"),
                nsfw = (b["nsfw"] as? JsonPrimitive)?.contentOrNull == "true",
                jar = jarName,
            )
            unload(internalName)
            val loaded = load(dir, meta)
            if (loaded.error != null) {
                unload(internalName)
                jar.delete()
                throw AddonException(500, "internal", "Installed ${meta.name} but it failed to load: ${loaded.error}")
            }
            File(dir, "plugin.json").writeText(json.encodeToString(JsonObject.serializer(), meta.toJson()))
            register(loaded)
            dir.listFiles { f -> f.name.endsWith(".jar") && f.name != jarName }?.forEach { it.delete() }
            loaded.toJson().toString()
        } finally {
            cs3.delete()
        }
    }

    override fun uninstall(pkg: String): Boolean {
        if (!pkg.startsWith(PKG_PREFIX)) return false
        val name = pkg.removePrefix(PKG_PREFIX)
        synchronized(installLock) {
            val existed = unload(name) != null
            val dir = File(root, name)
            if (!dir.exists()) return existed
            if (!dir.deleteRecursively() && dir.exists()) {
                // Windows keeps the jar locked while its classes are referenced; finish at next start.
                dir.mkdirs()
                File(dir, ".deleted").writeText("")
                File(dir, "plugin.json").delete()
            }
            return true
        }
    }

    override fun hasSource(id: Long): Boolean = sources.containsKey(id)

    override fun sourceCall(id: Long, method: String, op: String, query: Map<String, String>, body: String?): String {
        val api = sources[id] ?: throw AddonException(404, "notfound", "No installed Cloudstream source with id $id")
        val b = body?.takeIf { it.isNotBlank() }?.let {
            try {
                json.parseToJsonElement(it) as? JsonObject
            } catch (e: Exception) {
                throw AddonException(400, "internal", "Body is not JSON: ${e.message}")
            } ?: throw AddonException(400, "internal", "Body must be a JSON object")
        }
        return calls.call(api, method, op, query, b).toString()
    }

    // ------------------------------------------------------------ loading

    private data class Manifest(val name: String, val pluginClassName: String, val version: Int, val requiresResources: Boolean)

    private fun readManifest(cs3: File): Manifest {
        val text = try {
            ZipFile(cs3).use { zip ->
                val entry = zip.getEntry("manifest.json") ?: throw AddonException(400, "parse", "Not a Cloudstream plugin: no manifest.json")
                if (zip.getEntry("classes.dex") == null) throw AddonException(400, "parse", "Not a Cloudstream plugin: no classes.dex")
                zip.getInputStream(entry).readBytes().toString(Charsets.UTF_8)
            }
        } catch (e: java.util.zip.ZipException) {
            throw AddonException(400, "parse", "Not a Cloudstream plugin (not a zip): ${e.message}")
        }
        val o = try {
            json.parseToJsonElement(text).jsonObject
        } catch (e: Exception) {
            throw AddonException(400, "parse", "Bad manifest.json: ${e.message}")
        }
        val cls = o.str("pluginClassName") ?: throw AddonException(400, "parse", "manifest.json has no pluginClassName")
        return Manifest(
            name = o.str("name") ?: cls.substringAfterLast('.'),
            pluginClassName = cls,
            version = (o["version"] as? JsonPrimitive)?.intOrNull ?: 0,
            requiresResources = (o["requiresResources"] as? JsonPrimitive)?.contentOrNull == "true",
        )
    }

    private fun load(dir: File, meta: PluginMeta): LoadedPlugin {
        val jar = File(dir, meta.jar)
        if (!jar.isFile) return LoadedPlugin(meta, null, null, emptyList(), "converted jar ${meta.jar} is missing")
        val loader = URLClassLoader(arrayOf(jar.toURI().toURL()), javaClass.classLoader)
        val filename = File(dir, "plugin.cs3").absolutePath
        val before = APIHolder.allProviders.withLock { APIHolder.allProviders.toList() }.toSet()
        val extractorsBefore = extractorApis.withLock { extractorApis.toList() }.size
        return try {
            val plugin = loader.loadClass(meta.pluginClassName).getDeclaredConstructor().newInstance() as BasePlugin
            plugin.filename = filename
            if (plugin is Plugin) plugin.load(host.context as android.content.Context) else plugin.load()
            val added = APIHolder.allProviders.withLock { APIHolder.allProviders.toList() }
                .filter { it !in before || it.sourcePlugin == filename }
                .distinct()
            val apis = added.map { sourceId(meta.internalName, it) to it }
            val extractors = extractorApis.withLock { extractorApis.toList() }.size - extractorsBefore
            if (apis.isEmpty() && extractors <= 0) {
                LoadedPlugin(meta, loader, plugin, emptyList(), "the plugin registered no providers")
            } else {
                LoadedPlugin(meta, loader, plugin, apis)
            }
        } catch (t: Throwable) {
            val root = rootCause(t)
            host.log("cloudstream: ${meta.internalName} failed to load: $root")
            if (System.getenv("INK_BRIDGE_VERBOSE") != null) t.printStackTrace()
            LoadedPlugin(meta, loader, null, emptyList(), describe(root))
        }
    }

    private fun register(p: LoadedPlugin) {
        installed[p.meta.internalName] = p
        for ((sid, api) in p.apis) {
            val prev = sources.put(sid, api)
            if (prev != null && prev !== api) host.log("cloudstream: source id $sid (${api.name}) is shared by two plugins")
        }
    }

    private fun unload(internalName: String): LoadedPlugin? {
        val p = installed.remove(internalName) ?: return null
        for ((sid, _) in p.apis) sources.remove(sid)
        runCatching { p.plugin?.beforeUnload() }
        val apis = p.apis.map { it.second }.toSet()
        APIHolder.allProviders.withLock { APIHolder.allProviders.removeAll { it in apis } }
        val filename = p.plugin?.filename
        if (filename != null) extractorApis.withLock { extractorApis.removeAll { it.sourcePlugin == filename } }
        runCatching { p.loader?.close() }
        return p
    }

    private fun LoadedPlugin.toJson() = buildJsonObject {
        put("pkg", PKG_PREFIX + meta.internalName)
        put("name", meta.name)
        put("versionName", meta.version.toString())
        put("versionCode", meta.version)
        val langs = apis.map { it.second.lang }.distinct()
        put("lang", if (langs.size == 1) langs[0] else "all")
        put("nsfw", meta.nsfw || apis.any { (_, a) -> a.supportedTypes.any { it.name == "NSFW" } })
        put("libVersion", 0)
        put("kind", "anime")
        put("type", "cloudstream")
        put("iconUrl", meta.iconUrl)
        put("sources", JsonArray(apis.map { (sid, api) -> sourceJson(sid, api) }))
        if (error != null) put("error", error)
    }

    private fun sourceJson(sid: Long, api: MainAPI) = buildJsonObject {
        put("id", sid.toString())
        put("name", api.name)
        put("lang", api.lang)
        put("baseUrl", api.mainUrl)
        put("supportsLatest", api.hasMainPage && api.mainPage.size > 1)
        put("configurable", false)
        put("types", JsonArray(api.supportedTypes.map { JsonPrimitive(it.name) }))
    }

    /** Stable per plugin and provider, like Aniyomi's ids: the first 63 bits of an MD5. */
    private fun sourceId(internalName: String, api: MainAPI): Long {
        val d = MessageDigest.getInstance("MD5").digest("cloudstream/$internalName/${api.name}/${api.lang}".toByteArray())
        return (0..7).fold(0L) { acc, i -> acc or ((d[i].toLong() and 0xff) shl (8 * (7 - i))) } and Long.MAX_VALUE
    }

    private fun download(url: String, to: File) {
        val uri = try {
            URI(url).also { require(it.scheme == "https" || it.scheme == "http") }
        } catch (e: Exception) {
            throw AddonException(400, "notfound", "Bad URL: $url")
        }
        val req = HttpRequest.newBuilder(uri).timeout(Duration.ofMinutes(5))
            .header("User-Agent", host.userAgent ?: "ink-bridge")
            .GET().build()
        val res = try {
            http.send(req, HttpResponse.BodyHandlers.ofFile(to.toPath()))
        } catch (e: java.io.IOException) {
            throw AddonException(502, "network", "Download failed: ${e.message ?: e.javaClass.simpleName}")
        }
        if (res.statusCode() !in 200..299) throw AddonException(502, "network", "Download failed (HTTP ${res.statusCode()}): $url")
    }

    companion object {
        /** Prefix of a plugin's `pkg` in the bridge's extension list, so it can't clash with an APK's. */
        const val PKG_PREFIX = "cs3:"
    }
}

internal fun JsonObject.str(key: String): String? = (this[key] as? JsonPrimitive)?.contentOrNull

internal fun rootCause(t: Throwable): Throwable {
    var c: Throwable = t
    while (true) {
        val next: Throwable? = when (c) {
            is java.lang.reflect.InvocationTargetException -> c.targetException
            is ExceptionInInitializerError -> c.exception
            else -> null
        }
        if (next == null || next === c) return c
        c = next
    }
}

internal fun describe(t: Throwable): String = when (t) {
    is NoClassDefFoundError, is ClassNotFoundException -> {
        val missing = (t.message ?: "").replace('/', '.')
        when {
            missing.startsWith("android.") || missing.startsWith("androidx.") ->
                "needs the Android API $missing, which ink-bridge does not provide"
            missing.startsWith("com.lagradost.cloudstream3.") ->
                "uses $missing from the Cloudstream app, which ink-cloudstream does not provide"
            else -> "missing class $missing"
        }
    }
    is NoSuchMethodError, is NoSuchFieldError, is AbstractMethodError, is IncompatibleClassChangeError ->
        "built against a Cloudstream version this add-on does not match (${t.javaClass.simpleName}: ${t.message})"
    else -> "${t.javaClass.simpleName}: ${t.message}"
}
