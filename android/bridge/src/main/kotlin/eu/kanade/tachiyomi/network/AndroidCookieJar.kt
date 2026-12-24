package eu.kanade.tachiyomi.network

import android.webkit.CookieManager
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.HttpUrl
import java.io.File

/** The WebView's cookies, as in Aniyomi and Mihon, so extensions share sign-ins with Ink's Web tab. */
class AndroidCookieJar(@Suppress("UNUSED_PARAMETER") file: File) : CookieJar {
    private val manager = CookieManager.getInstance()

    override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
        cookies.forEach { manager.setCookie(url.toString(), it.toString()) }
    }

    override fun loadForRequest(url: HttpUrl): List<Cookie> = get(url)

    fun get(url: HttpUrl): List<Cookie> =
        manager.getCookie(url.toString())?.split(";")?.mapNotNull { Cookie.parse(url, it.trim()) } ?: emptyList()

    fun add(url: HttpUrl, setCookieHeaders: List<String>) =
        setCookieHeaders.forEach { manager.setCookie(url.toString(), it) }

    fun remove(url: HttpUrl, cookieNames: List<String>? = null, maxAge: Int = -1): Int {
        val names = get(url).map { it.name }.filter { cookieNames == null || it in cookieNames }
        names.forEach { manager.setCookie(url.toString(), "$it=;Max-Age=$maxAge") }
        return names.size
    }

    fun removeAll() = manager.removeAllCookies(null)
}
