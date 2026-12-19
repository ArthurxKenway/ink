package app.ink.bridge.shosetsu

import app.ink.bridge.BridgeError
import eu.kanade.tachiyomi.network.NetworkHelper
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.Request
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.get
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/** What the bridge records about an installed Shosetsu extension (shosetsu/ext/<id>/extension.json). */
data class ShosetsuMeta(
    /** The extension's id in its repository index. */
    val id: Int,
    val name: String,
    val lang: String,
    val version: String,
    val scriptUrl: String,
    /** The repository's index.json URL; its libraries are under lib/ next to it. */
    val repoUrl: String,
    val iconUrl: String?,
) {
    fun toJson(): JsonObject = buildJsonObject {
        put("id", id)
        put("name", name)
        put("lang", lang)
        put("version", version)
        put("scriptUrl", scriptUrl)
        put("repoUrl", repoUrl)
        put("iconUrl", iconUrl)
    }

    companion object {
        fun fromJson(o: JsonObject) = ShosetsuMeta(
            id = o["id"]!!.jsonPrimitive.int,
            name = o["name"]!!.jsonPrimitive.content,
            lang = o["lang"]?.jsonPrimitive?.contentOrNull ?: "",
            version = o["version"]?.jsonPrimitive?.contentOrNull ?: "0",
            scriptUrl = o["scriptUrl"]!!.jsonPrimitive.content,
            repoUrl = o["repoUrl"]!!.jsonPrimitive.content,
            iconUrl = o["iconUrl"]?.jsonPrimitive?.contentOrNull,
        )
    }
}

/**
 * Installs Shosetsu novel extensions (Lua scripts from a user-added repository) and
 * runs them with [ShosetsuRuntime]. Scripts load lazily, on first use, so a bridge
 * start costs nothing for novels nobody opens.
 */
class ShosetsuManager(private val root: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val metas = ConcurrentHashMap<Int, ShosetsuMeta>()
    private val loaded = ConcurrentHashMap<Int, ShosetsuExtension>()
    private val errors = ConcurrentHashMap<Int, String>()
    private val installLock = Any()
    private val extDir = File(root, "ext")
    private val libDir = File(root, "lib")

    init {
        extDir.mkdirs()
        libDir.mkdirs()
        extDir.listFiles { f -> f.isDirectory }?.forEach { dir ->
            val f = File(dir, "extension.json")
            if (!f.isFile) return@forEach
            try {
                val m = ShosetsuMeta.fromJson(json.parseToJsonElement(f.readText()).jsonObject)
                metas[m.id] = m
            } catch (e: Exception) {
                System.err.println("[ink-bridge] bad Shosetsu metadata in $f: $e")
            }
        }
        System.err.println("[ink-bridge] ${metas.size} Shosetsu extension(s) installed")
    }

    /** Installed extensions, loaded or not, for Ink's source list. */
    fun list(): List<JsonObject> = metas.values.sortedBy { it.name.lowercase() }.map { m ->
        loaded[m.id]?.infoJson() ?: buildJsonObject {
            put("id", m.id)
            put("name", m.name)
            put("lang", m.lang)
            put("version", m.version)
            put("iconUrl", m.iconUrl)
            put("hasSearch", true)
            put("supportsLatest", true)
            errors[m.id]?.let { put("error", it) }
        }
    }

    fun extension(id: Int): ShosetsuExtension {
        loaded[id]?.let { return it }
        val meta = metas[id] ?: throw BridgeError(404, "notfound", "No installed Shosetsu extension with id $id")
        synchronized(installLock) {
            loaded[id]?.let { return it }
            val script = File(File(extDir, "$id"), "script.lua")
            if (!script.isFile) throw BridgeError(500, "internal", "${meta.name} is missing its script; reinstall it")
            val ext = try {
                load(meta, script.readText())
            } catch (e: Exception) {
                errors[id] = e.message ?: e.javaClass.simpleName
                throw e
            }
            errors.remove(id)
            loaded[id] = ext
            return ext
        }
    }

    fun install(id: Int, name: String, lang: String, version: String, scriptUrl: String, repoUrl: String, iconUrl: String?, md5: String?): JsonObject =
        synchronized(installLock) {
            val code = fetch(scriptUrl)
            if (!md5.isNullOrBlank()) {
                val got = MessageDigest.getInstance("MD5").digest(code.toByteArray()).joinToString("") { "%02x".format(it) }
                if (!got.equals(md5, ignoreCase = true)) System.err.println("[ink-bridge] $name: script MD5 is $got, the index says $md5")
            }
            // Fresh copies of the repository's libraries, so an update picks up theirs too.
            repoLibDir(repoUrl).deleteRecursively()
            val meta = ShosetsuMeta(id, name, lang, version, scriptUrl, repoUrl, iconUrl)
            val ext = load(meta, code)
            if (ext.scriptId != null && ext.scriptId != id) {
                System.err.println("[ink-bridge] $name: the script says id ${ext.scriptId}, the index $id")
            }
            val dir = File(extDir, "$id").apply { mkdirs() }
            File(dir, "script.lua").writeText(code)
            File(dir, "extension.json").writeText(json.encodeToString(JsonObject.serializer(), meta.toJson()))
            metas[id] = meta
            loaded[id] = ext
            errors.remove(id)
            ext.infoJson()
        }

    fun uninstall(id: Int): Boolean = synchronized(installLock) {
        val existed = metas.remove(id) != null
        loaded.remove(id)
        errors.remove(id)
        File(extDir, "$id").deleteRecursively()
        existed
    }

    private fun load(meta: ShosetsuMeta, code: String): ShosetsuExtension {
        val rt = ShosetsuRuntime(meta.name) { lib -> library(meta.repoUrl, lib) }
        val table = synchronized(rt.lock) {
            try {
                rt.run(code, "${meta.name}.lua")
            } catch (e: org.luaj.vm2.LuaError) {
                throw luaFailure(meta.name, e)
            }
        }
        if (!table.istable()) throw BridgeError(500, "parse", "${meta.name} is not a Shosetsu extension (the script returned no extension table)")
        return ShosetsuExtension(meta, rt, table)
    }

    // ------------------------------------------------------------ repository libraries

    private fun repoBase(repoUrl: String): String =
        if (repoUrl.substringAfterLast('/').contains('.')) repoUrl.substringBeforeLast('/') else repoUrl.trimEnd('/')

    private fun repoLibDir(repoUrl: String): File {
        val key = MessageDigest.getInstance("SHA-256").digest(repoBase(repoUrl).toByteArray())
            .take(8).joinToString("") { "%02x".format(it) }
        return File(libDir, key)
    }

    private fun library(repoUrl: String, name: String): String {
        if (!name.matches(Regex("[A-Za-z0-9_.-]+")) || name.contains("..")) throw IOException("bad library name $name")
        val dir = repoLibDir(repoUrl)
        val file = File(dir, "$name.lua")
        if (file.isFile) return file.readText()
        val code = fetch("${repoBase(repoUrl)}/lib/$name.lua")
        dir.mkdirs()
        file.writeText(code)
        return code
    }

    private fun fetch(url: String): String {
        val client = Injekt.get<NetworkHelper>().client.newBuilder()
            .callTimeout(2, TimeUnit.MINUTES)
            .build()
        val request = try {
            Request.Builder().url(url).build()
        } catch (e: IllegalArgumentException) {
            throw BridgeError(400, "notfound", "Bad URL: $url")
        }
        try {
            client.newCall(request).execute().use { res ->
                if (!res.isSuccessful) throw BridgeError(502, "network", "Download failed (HTTP ${res.code}): $url")
                return res.body.string()
            }
        } catch (e: IOException) {
            throw BridgeError(502, "network", "Download failed: ${e.message ?: e.javaClass.simpleName}")
        }
    }
}
