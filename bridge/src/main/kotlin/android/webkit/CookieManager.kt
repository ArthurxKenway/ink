package android.webkit

import eu.kanade.tachiyomi.network.NetworkHelper
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.get

/**
 * android.webkit.CookieManager without a WebView: reads and writes the bridge's
 * cookie jar, so extensions that share cookies with "the WebView" share them with
 * the OkHttp client instead (which is what Aniyomi's jar does too).
 */
open class CookieManager protected constructor() {
    private val jar get() = Injekt.get<NetworkHelper>().cookieJar

    open fun setAcceptCookie(accept: Boolean) {}
    open fun acceptCookie(): Boolean = true

    open fun setCookie(url: String, value: String) {
        val u = url.toHttpUrlOrNull() ?: return
        jar.add(u, listOf(value))
    }

    open fun setCookie(url: String, value: String, callback: ValueCallback<Boolean>?) {
        setCookie(url, value)
        callback?.onReceiveValue(true)
    }

    /** Same format as Android: "a=1; b=2", or null when there are none. */
    open fun getCookie(url: String): String? {
        val u = url.toHttpUrlOrNull() ?: return null
        return jar.get(u).takeIf { it.isNotEmpty() }?.joinToString("; ") { "${it.name}=${it.value}" }
    }

    open fun removeSessionCookies(callback: ValueCallback<Boolean>?) {
        callback?.onReceiveValue(true)
    }

    open fun removeAllCookies(callback: ValueCallback<Boolean>?) {
        jar.removeAll()
        callback?.onReceiveValue(true)
    }

    @Deprecated("Android API")
    open fun removeAllCookie() = jar.removeAll()

    open fun hasCookies(): Boolean = true
    open fun flush() {}

    companion object {
        private val shared by lazy { CookieManager() }

        @JvmStatic
        fun getInstance(): CookieManager = shared
    }
}
