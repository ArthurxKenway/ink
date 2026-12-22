package app.ink.bridge

import com.googlecode.d2j.dex.BaseDexExceptionHandler
import com.googlecode.d2j.dex.Dex2jar
import eu.kanade.tachiyomi.animesource.AnimeCatalogueSource
import eu.kanade.tachiyomi.animesource.AnimeSource
import eu.kanade.tachiyomi.animesource.AnimeSourceFactory
import eu.kanade.tachiyomi.animesource.online.AnimeHttpSource
import eu.kanade.tachiyomi.network.NetworkHelper
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlinx.serialization.json.put
import net.dongliu.apk.parser.ApkFile
import okhttp3.Request
import org.w3c.dom.Element
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.get
import eu.kanade.tachiyomi.source.Source as MangaSource
import ireader.core.source.Source as NovelSource
import java.io.File
import java.io.IOException
import java.net.URL
import java.net.URLClassLoader
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import javax.xml.parsers.DocumentBuilderFactory

/** What the bridge records about an installed extension (data/extensions/<pkg>/extension.json). */
data class ExtensionMeta(
    val pkg: String,
    val name: String,
    val versionName: String,
    val versionCode: Long,
    val libVersion: Double,
    val nsfw: Boolean,
    val classes: List<String>,
    val jar: String,
    val apkUrl: String?,
    val iconUrl: String?,
    /** "anime" (Aniyomi), "manga" (Mihon / Tachiyomi) or "novel" (IReader). */
    val kind: String = "anime",
) {
    fun toJson(): JsonObject = buildJsonObject {
        put("pkg", pkg)
        put("name", name)
        put("versionName", versionName)
        put("versionCode", versionCode)
        put("libVersion", libVersion)
        put("nsfw", nsfw)
        put("classes", kotlinx.serialization.json.JsonArray(classes.map { kotlinx.serialization.json.JsonPrimitive(it) }))
        put("jar", jar)
        put("apkUrl", apkUrl)
        put("iconUrl", iconUrl)
        put("kind", kind)
    }

    companion object {
        fun fromJson(o: JsonObject) = ExtensionMeta(
            pkg = o["pkg"]!!.jsonPrimitive.content,
            name = o["name"]!!.jsonPrimitive.content,
            versionName = o["versionName"]!!.jsonPrimitive.content,
            versionCode = o["versionCode"]!!.jsonPrimitive.long,
            libVersion = o["libVersion"]?.jsonPrimitive?.content?.toDoubleOrNull() ?: 0.0,
            nsfw = o["nsfw"]?.jsonPrimitive?.booleanOrNull ?: false,
            classes = (o["classes"] as? kotlinx.serialization.json.JsonArray)?.map { it.jsonPrimitive.content } ?: emptyList(),
            jar = o["jar"]!!.jsonPrimitive.content,
            apkUrl = o["apkUrl"]?.jsonPrimitive?.contentOrNull,
            iconUrl = o["iconUrl"]?.jsonPrimitive?.contentOrNull,
            kind = o["kind"]?.jsonPrimitive?.contentOrNull ?: "anime",
        )
    }
}

class LoadedExtension(
    val meta: ExtensionMeta,
    val loader: URLClassLoader?,
    val sources: List<AnimeCatalogueSource>,
    val error: String? = null,
    val mangaSources: List<MangaSource> = emptyList(),
    val novelSources: List<NovelSource> = emptyList(),
)

/**
 * Installs Aniyomi extension APKs and loads them, the way Suwayomi-Server does for
 * Mihon: read the manifest metadata, convert classes*.dex to a JAR with dex2jar,
 * and load that JAR with a child-first class loader on top of the bridge's own
 * source-api / Android-compat classes.
 */
class ExtensionManager(private val root: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val installed = ConcurrentHashMap<String, LoadedExtension>()
    private val sources = ConcurrentHashMap<Long, Pair<AnimeCatalogueSource, String>>()
    private val mangaSources = ConcurrentHashMap<Long, Pair<MangaSource, String>>()
    private val novelSources = ConcurrentHashMap<Long, Pair<NovelSource, String>>()
    private val installLock = Any()

    init {
        root.mkdirs()
    }

    fun extensions(): List<LoadedExtension> = installed.values.sortedBy { it.meta.name.lowercase() }

    fun source(id: Long): AnimeCatalogueSource? = sources[id]?.first

    fun mangaSource(id: Long): MangaSource? = mangaSources[id]?.first

    fun novelSource(id: Long): NovelSource? = novelSources[id]?.first

    /** Loads everything installed earlier; one broken extension does not stop the others. */
    fun loadInstalled() {
        root.listFiles { f -> f.isDirectory }?.forEach { dir ->
            if (File(dir, ".deleted").exists()) {
                if (!dir.deleteRecursively()) System.err.println("[ink-bridge] could not remove $dir")
                return@forEach
            }
            val metaFile = File(dir, "extension.json")
            if (!metaFile.isFile) return@forEach
            val meta = try {
                ExtensionMeta.fromJson(json.parseToJsonElement(metaFile.readText()).jsonObject)
            } catch (e: Exception) {
                System.err.println("[ink-bridge] bad metadata in $metaFile: $e")
                return@forEach
            }
            // Old converted jars from previous versions that were still locked when replaced.
            dir.listFiles { f -> f.name.endsWith(".jar") && f.name != meta.jar }?.forEach { it.delete() }
            register(load(dir, meta))
        }
        System.err.println("[ink-bridge] loaded ${installed.size} extension(s), ${sources.size} anime, ${mangaSources.size} manga and ${novelSources.size} novel source(s)")
    }

    fun install(pkg: String?, apkUrl: String, iconUrl: String?): LoadedExtension = synchronized(installLock) {
        val tmpDir = File(root, ".tmp").apply { mkdirs() }
        val apk = File.createTempFile("ext", ".apk", tmpDir)
        try {
            download(apkUrl, apk)
            val info = readManifest(apk)
            if (pkg != null && pkg.isNotBlank() && pkg != info.pkg) {
                throw BridgeError(400, "parse", "The APK is ${info.pkg}, not $pkg")
            }
            val dir = File(root, info.pkg).apply { mkdirs() }
            File(dir, ".deleted").delete()
            val digest = MessageDigest.getInstance("SHA-256").digest(apk.readBytes())
                .take(4).joinToString("") { "%02x".format(it) }
            // Unique per install: a jar still held by a loaded class loader cannot be overwritten on Windows.
            val jarName = "${info.versionCode}-$digest-${System.currentTimeMillis()}.jar"
            val jarFile = File(dir, jarName)
            dex2jar(apk, jarFile)
            apk.copyTo(File(dir, "extension.apk"), overwrite = true)

            val meta = ExtensionMeta(
                pkg = info.pkg,
                name = info.name,
                versionName = info.versionName,
                versionCode = info.versionCode,
                libVersion = info.libVersion,
                nsfw = info.nsfw,
                classes = info.classes,
                jar = jarName,
                apkUrl = apkUrl,
                iconUrl = iconUrl,
                kind = info.kind,
            )
            val loaded = load(dir, meta)
            if (loaded.error != null) {
                jarFile.delete()
                throw BridgeError(500, "internal", "Installed ${info.name} but it failed to load: ${loaded.error}")
            }
            unload(info.pkg)
            File(dir, "extension.json").writeText(json.encodeToString(JsonObject.serializer(), meta.toJson()))
            register(loaded)
            // Previous jars stay locked by their class loader on Windows until it is collected; best effort.
            dir.listFiles { f -> f.name.endsWith(".jar") && f.name != jarName }?.forEach { it.delete() }
            if (!iconUrl.isNullOrBlank()) runCatching { download(iconUrl, File(dir, "icon.png")) }
            loaded
        } finally {
            apk.delete()
        }
    }

    fun uninstall(pkg: String): Boolean {
        synchronized(installLock) {
            val existed = unload(pkg) != null
            val dir = File(root, pkg)
            if (!dir.exists()) return existed
            if (!dir.deleteRecursively() && dir.exists()) {
                // Windows keeps the jar locked while its classes are referenced; finish at next start.
                dir.mkdirs()
                File(dir, ".deleted").writeText("")
                File(dir, "extension.json").delete()
            }
            return true
        }
    }

    private fun register(ext: LoadedExtension) {
        installed[ext.meta.pkg] = ext
        for (s in ext.sources) {
            val prev = sources.put(s.id, s to ext.meta.pkg)
            if (prev != null && prev.second != ext.meta.pkg) {
                System.err.println("[ink-bridge] source id ${s.id} of ${ext.meta.pkg} replaces one from ${prev.second}")
            }
        }
        for (s in ext.mangaSources) {
            val prev = mangaSources.put(s.id, s to ext.meta.pkg)
            if (prev != null && prev.second != ext.meta.pkg) {
                System.err.println("[ink-bridge] manga source id ${s.id} of ${ext.meta.pkg} replaces one from ${prev.second}")
            }
        }
        for (s in ext.novelSources) {
            val prev = novelSources.put(s.id, s to ext.meta.pkg)
            if (prev != null && prev.second != ext.meta.pkg) {
                System.err.println("[ink-bridge] novel source id ${s.id} of ${ext.meta.pkg} replaces one from ${prev.second}")
            }
        }
    }

    private fun unload(pkg: String): LoadedExtension? {
        val old = installed.remove(pkg) ?: return null
        sources.entries.removeIf { it.value.second == pkg }
        mangaSources.entries.removeIf { it.value.second == pkg }
        novelSources.entries.removeIf { it.value.second == pkg }
        runCatching { old.loader?.close() }
        return old
    }

    private fun load(dir: File, meta: ExtensionMeta): LoadedExtension {
        val jar = File(dir, meta.jar)
        if (!jar.isFile) return LoadedExtension(meta, null, emptyList(), "converted jar is missing; reinstall the extension")
        val loader = ChildFirstClassLoader(arrayOf(jar.toURI().toURL()), javaClass.classLoader)
        if (meta.kind == "manga") return loadManga(meta, loader)
        if (meta.kind == "novel") return loadNovel(dir, meta, loader)
        return try {
            val instances = meta.classes.flatMap { className ->
                val obj = Class.forName(className, false, loader).getDeclaredConstructor().newInstance()
                when (obj) {
                    is AnimeSource -> listOf(obj)
                    is AnimeSourceFactory -> obj.createSources()
                    else -> throw IllegalStateException("$className is neither an AnimeSource nor an AnimeSourceFactory")
                }
            }
            val catalogue = instances.filterIsInstance<AnimeCatalogueSource>()
            if (catalogue.isEmpty()) throw IllegalStateException("no anime sources found")
            // Touch lazily-computed values now so a broken source fails at load time, not on first use.
            catalogue.forEach { it.id; it.name; it.lang; if (it is AnimeHttpSource) it.baseUrl }
            LoadedExtension(meta, loader, catalogue)
        } catch (t: Throwable) {
            val cause = rootCause(t)
            System.err.println("[ink-bridge] failed to load ${meta.pkg}: $cause")
            runCatching { loader.close() }
            LoadedExtension(meta, null, emptyList(), describeLoadError(cause))
        }
    }

    private fun loadManga(meta: ExtensionMeta, loader: URLClassLoader): LoadedExtension = try {
        val instances = meta.classes.flatMap { className ->
            when (val obj = Class.forName(className, false, loader).getDeclaredConstructor().newInstance()) {
                is MangaSource -> listOf(obj)
                is eu.kanade.tachiyomi.source.SourceFactory -> obj.createSources()
                else -> throw IllegalStateException("$className is neither a Source nor a SourceFactory")
            }
        }
        if (instances.isEmpty()) throw IllegalStateException("no manga sources found")
        instances.forEach { it.id; it.name; it.language; if (it is eu.kanade.tachiyomi.source.online.HttpSource) it.baseUrl }
        LoadedExtension(meta, loader, emptyList(), mangaSources = instances)
    } catch (t: Throwable) {
        val cause = rootCause(t)
        System.err.println("[ink-bridge] failed to load ${meta.pkg}: $cause")
        runCatching { loader.close() }
        LoadedExtension(meta, null, emptyList(), describeLoadError(cause))
    }

    /**
     * IReader sources take ireader.core.source.Dependencies in their constructor, as IReader's
     * own desktop loader (DesktopCatalogLoader) creates them.
     */
    private fun loadNovel(dir: File, meta: ExtensionMeta, loader: URLClassLoader): LoadedExtension = try {
        val deps = ireader.core.source.Dependencies(IReaderRuntime.httpClients, IReaderRuntime.preferences(dir))
        val instances = meta.classes.map { className ->
            val cls = Class.forName(className, false, loader)
            val obj = runCatching { cls.getConstructor(ireader.core.source.Dependencies::class.java) }.getOrNull()?.newInstance(deps)
                ?: cls.getDeclaredConstructor().newInstance()
            obj as? NovelSource ?: throw IllegalStateException("$className is not an IReader source")
        }
        if (instances.isEmpty()) throw IllegalStateException("no novel sources found")
        instances.forEach { it.id; it.name; it.lang; if (it is ireader.core.source.HttpSource) it.baseUrl }
        LoadedExtension(meta, loader, emptyList(), novelSources = instances)
    } catch (t: Throwable) {
        val cause = rootCause(t)
        System.err.println("[ink-bridge] failed to load ${meta.pkg}: $cause")
        runCatching { loader.close() }
        LoadedExtension(meta, null, emptyList(), describeLoadError(cause))
    }

    private data class ManifestInfo(
        val pkg: String,
        val name: String,
        val versionName: String,
        val versionCode: Long,
        val libVersion: Double,
        val nsfw: Boolean,
        val classes: List<String>,
        val kind: String,
    )

    private fun readManifest(apk: File): ManifestInfo {
        val (xml, meta) = try {
            ApkFile(apk).use { it.manifestXml to it.apkMeta }
        } catch (e: Exception) {
            throw BridgeError(400, "parse", "Not a readable APK: ${e.message}")
        }
        val pkg = meta.packageName
        val doc = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(xml.byteInputStream())
        val features = doc.getElementsByTagName("uses-feature").let { nl ->
            (0 until nl.length).map { (nl.item(it) as Element).getAttribute("android:name") }
        }
        val metaData = doc.getElementsByTagName("meta-data").let { nl ->
            (0 until nl.length).associate {
                val e = nl.item(it) as Element
                e.getAttribute("android:name") to e.getAttribute("android:value")
            }
        }
        // Aniyomi anime extensions, Mihon / Tachiyomi manga ones (and their forks'), or IReader novel ones.
        val kind = when {
            FEATURE in features -> "anime"
            MANGA_FEATURE in features -> "manga"
            IREADER_FEATURE in features -> "novel"
            else -> throw BridgeError(400, "parse", "$pkg is not an Aniyomi, Mihon or IReader extension")
        }
        if (kind == "novel") return readIReaderManifest(meta, metaData)
        val prefix = if (kind == "anime") FEATURE else MANGA_FEATURE
        val versionName = meta.versionName ?: "0"
        // Newer Mihon (tachiyomix) extensions state these in their own keys.
        val libVersion = metaData["tachiyomix.extensionLib"]?.toDoubleOrNull()?.takeIf { it > 0 }
            ?: versionName.substringBeforeLast('.').toDoubleOrNull() ?: 0.0
        val (min, max) = if (kind == "anime") LIB_MIN to LIB_MAX else MANGA_LIB_MIN to MANGA_LIB_MAX
        if (libVersion < min || libVersion > max) {
            System.err.println("[ink-bridge] $pkg uses extensions-lib $libVersion; supported is $min..$max, trying anyway")
        }
        val classValue = metaData["$prefix.class"]?.takeIf { it.isNotBlank() }
            ?: metaData["$prefix.factory"]?.takeIf { it.isNotBlank() }
            ?: throw BridgeError(400, "parse", "$pkg does not declare $prefix.class")
        val classes = classValue.split(';').map { it.trim() }.filter { it.isNotEmpty() }.map {
            if (it.startsWith(".")) pkg + it else it
        }
        val label = metaData["tachiyomix.name"]?.takeIf { it.isNotBlank() && !it.startsWith("@") }
            ?: meta.label?.takeIf { it.isNotBlank() && !it.startsWith("@") } ?: pkg.substringAfterLast('.')
        return ManifestInfo(
            pkg = pkg,
            name = label.removePrefix("Aniyomi: ").removePrefix("Tachiyomi: ").removePrefix("Mihon: ").trim(),
            versionName = versionName,
            versionCode = meta.versionCode ?: 0L,
            libVersion = libVersion,
            nsfw = metaData["$prefix.nsfw"] == "1" || metaData["$prefix.nsfw"] == "true" ||
                metaData["tachiyomix.contentWarning"] in setOf("1", "2"), // mixed, NSFW
            classes = classes,
            kind = kind,
        )
    }

    private fun readIReaderManifest(meta: net.dongliu.apk.parser.bean.ApkMeta, metaData: Map<String, String>): ManifestInfo {
        val pkg = meta.packageName
        val versionName = meta.versionName ?: "0"
        // IReader puts its source-api major version first in versionName (2.x today).
        val libVersion = versionName.substringBefore('.').toDoubleOrNull() ?: 0.0
        if (libVersion < IREADER_LIB_MIN || libVersion > IREADER_LIB_MAX) {
            System.err.println("[ink-bridge] $pkg uses IReader lib $libVersion; supported is $IREADER_LIB_MIN..$IREADER_LIB_MAX, trying anyway")
        }
        val cls = metaData[IREADER_META_CLASS]?.takeIf { it.isNotBlank() }
            ?: throw BridgeError(400, "parse", "$pkg does not declare $IREADER_META_CLASS")
        val label = meta.label?.takeIf { it.isNotBlank() && !it.startsWith("@") } ?: pkg.substringAfterLast('.')
        return ManifestInfo(
            pkg = pkg,
            name = label.removePrefix("IReader: ").removePrefix("IReader ").trim(),
            versionName = versionName,
            versionCode = meta.versionCode ?: 0L,
            libVersion = libVersion,
            nsfw = metaData[IREADER_META_NSFW] == "1" || metaData[IREADER_META_NSFW] == "true",
            classes = listOf(if (cls.startsWith(".")) pkg + cls else cls),
            kind = "novel",
        )
    }

    private fun dex2jar(apk: File, out: File) {
        try {
            val handler = BaseDexExceptionHandler()
            Dex2jar.from(apk.readBytes())
                .withExceptionHandler(handler)
                .reUseReg(false)
                .topoLogicalSort()
                .skipDebug(true)
                .optimizeSynchronized(false)
                .printIR(false)
                .noCode(false)
                .skipExceptions(false)
                .dontSanitizeNames(true)
                // Dalvik code has no stack map frames; class files for Java 7+ need them to verify.
                .computeFrames(true)
                .to(out.toPath())
        } catch (e: Exception) {
            out.delete()
            throw BridgeError(500, "internal", "dex2jar could not convert the APK: ${e.message}")
        }
        if (!out.isFile) throw BridgeError(500, "internal", "dex2jar produced no output")
    }

    private fun download(url: String, to: File) {
        val client = Injekt.get<NetworkHelper>().client.newBuilder()
            .callTimeout(5, TimeUnit.MINUTES)
            .readTimeout(60, TimeUnit.SECONDS)
            .build()
        val request = try {
            Request.Builder().url(url).build()
        } catch (e: IllegalArgumentException) {
            throw BridgeError(400, "notfound", "Bad URL: $url")
        }
        try {
            client.newCall(request).execute().use { res ->
                if (!res.isSuccessful) throw BridgeError(502, "network", "Download failed (HTTP ${res.code}): $url")
                to.outputStream().use { out -> res.body.byteStream().copyTo(out) }
            }
        } catch (e: IOException) {
            throw BridgeError(502, "network", "Download failed: ${e.message ?: e.javaClass.simpleName}")
        }
    }

    companion object {
        const val FEATURE = "tachiyomi.animeextension"
        const val META_CLASS = "tachiyomi.animeextension.class"
        const val META_FACTORY = "tachiyomi.animeextension.factory"
        const val META_NSFW = "tachiyomi.animeextension.nsfw"
        const val LIB_MIN = 12.0
        const val LIB_MAX = 17.0
        const val MANGA_FEATURE = "tachiyomi.extension"
        const val MANGA_LIB_MIN = 1.2
        const val MANGA_LIB_MAX = 1.9
        const val IREADER_FEATURE = "ireader"
        const val IREADER_META_CLASS = "source.class"
        const val IREADER_META_NSFW = "source.nsfw"
        const val IREADER_LIB_MIN = 1.0
        const val IREADER_LIB_MAX = 2.0
    }
}

fun rootCause(t: Throwable): Throwable {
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

fun describeLoadError(t: Throwable): String = when (t) {
    is NoClassDefFoundError, is ClassNotFoundException -> {
        val missing = (t.message ?: "").replace('/', '.')
        if (missing.startsWith("android.") || missing.startsWith("androidx.")) {
            "needs the Android API $missing, which ink-bridge does not provide"
        } else {
            "missing class $missing"
        }
    }
    is NoSuchMethodError, is NoSuchFieldError, is AbstractMethodError, is IncompatibleClassChangeError ->
        "built against an extensions-lib this bridge does not match (${t.javaClass.simpleName}: ${t.message})"
    else -> "${t.javaClass.simpleName}: ${t.message}"
}

/**
 * Child-first for the extension's own classes (and any libraries bundled in its APK),
 * parent-first for the shared API so that types like AnimeSource, OkHttpClient and
 * kotlin.* are the same classes on both sides.
 */
class ChildFirstClassLoader(urls: Array<URL>, parent: ClassLoader) : URLClassLoader(urls, parent) {
    override fun loadClass(name: String, resolve: Boolean): Class<*> {
        synchronized(getClassLoadingLock(name)) {
            findLoadedClass(name)?.let { return it }
            val c = if (PARENT_FIRST.any { name.startsWith(it) }) {
                try {
                    parent.loadClass(name)
                } catch (_: ClassNotFoundException) {
                    findClass(name)
                }
            } else {
                try {
                    findClass(name)
                } catch (_: ClassNotFoundException) {
                    parent.loadClass(name)
                }
            }
            if (resolve) resolveClass(c)
            return c
        }
    }

    override fun getResource(name: String): URL? = findResource(name) ?: super.getResource(name)

    companion object {
        private val PARENT_FIRST = listOf(
            "java.", "javax.", "jdk.", "sun.", "com.sun.", "org.w3c.", "org.xml.",
            "kotlin.", "kotlinx.", "okhttp3.", "okio.", "org.jsoup.", "rx.", "uy.kohesive.injekt.",
            "android.", "androidx.preference.", "app.cash.quickjs.", "org.json.", "fi.iki.elonen.",
            "eu.kanade.tachiyomi.animesource.", "eu.kanade.tachiyomi.network.", "eu.kanade.tachiyomi.util.",
            "eu.kanade.tachiyomi.torrentutils.", "eu.kanade.tachiyomi.AppInfo", "app.ink.bridge.",
            "org.mozilla.javascript.",
            "eu.kanade.tachiyomi.source.", "tachiyomi.core.", "mihon.core.", "androidx.compose.",
            // IReader's source-api and the libraries it hands to extensions.
            "ireader.core.", "io.ktor.", "com.fleeksoft.ksoup.", "co.touchlab.kermit.", "org.koin.",
            "com.google.gson.",
        )
    }
}
