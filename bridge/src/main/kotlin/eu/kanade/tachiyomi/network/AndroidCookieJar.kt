package eu.kanade.tachiyomi.network

import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption

/**
 * Cookie jar that survives restarts (Aniyomi uses the WebView CookieManager for this).
 * Name kept so extensions that reach for `network.cookieJar` still link.
 */
class AndroidCookieJar(private val file: File) : CookieJar {
    private val cookies = mutableListOf<Cookie>()

    init {
        load()
    }

    @Synchronized
    override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
        if (cookies.isEmpty()) return
        for (c in cookies) {
            this.cookies.removeAll { it.name == c.name && it.domain == c.domain && it.path == c.path }
            if (c.expiresAt > System.currentTimeMillis()) this.cookies += c
        }
        save()
    }

    override fun loadForRequest(url: HttpUrl): List<Cookie> = get(url)

    @Synchronized
    fun get(url: HttpUrl): List<Cookie> {
        val now = System.currentTimeMillis()
        if (cookies.removeAll { it.expiresAt <= now }) save()
        return cookies.filter { it.matches(url) }
    }

    /** Adds cookies obtained elsewhere (e.g. after Ink's WebView passed a bot check). */
    @Synchronized
    fun add(url: HttpUrl, setCookieHeaders: List<String>) {
        saveFromResponse(url, setCookieHeaders.mapNotNull { Cookie.parse(url, it) })
    }

    @Synchronized
    fun remove(url: HttpUrl, cookieNames: List<String>? = null, maxAge: Int = -1): Int {
        val matching = cookies.filter { it.matches(url) && (cookieNames == null || it.name in cookieNames) }
        cookies.removeAll(matching.toSet())
        save()
        return matching.size
    }

    @Synchronized
    fun removeAll() {
        cookies.clear()
        save()
    }

    private fun load() {
        if (!file.isFile) return
        try {
            val arr = JSONArray(file.readText())
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                val url = o.getString("url").toHttpUrlOrNull() ?: continue
                Cookie.parse(url, o.getString("cookie"))?.let { cookies += it }
            }
        } catch (e: Exception) {
            System.err.println("[ink-bridge] could not read cookies: $e")
        }
    }

    private fun save() {
        val arr = JSONArray()
        for (c in cookies) {
            if (!c.persistent) continue
            val scheme = if (c.secure) "https" else "http"
            arr.put(JSONObject().put("url", "$scheme://${c.domain}${c.path}").put("cookie", c.toString()))
        }
        try {
            file.parentFile?.mkdirs()
            val tmp = File(file.path + ".tmp")
            tmp.writeText(arr.toString())
            Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
        } catch (e: Exception) {
            System.err.println("[ink-bridge] could not write cookies: $e")
        }
    }
}
