package ireader.core.http

import eu.kanade.tachiyomi.network.NetworkHelper
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.Request
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.get
import java.util.concurrent.TimeUnit

/**
 * Ink's stand-in for IReader's desktop BrowserEngine (the same public API, so IReader
 * extensions link against it). There is no browser here: a page is fetched with a plain
 * HTTP request through the bridge's client, without running its scripts. Unlike IReader's
 * desktop class it has no Cloudflare-bypass hooks. A page behind a bot check fails the way
 * any other request does.
 */
class BrowserEngine : BrowserEngineInterface {
    override suspend fun fetch(
        url: String,
        selector: String?,
        headers: Map<String, String>,
        timeout: Long,
        userAgent: String,
    ): BrowserResult = withContext(Dispatchers.IO) {
        val client = Injekt.get<NetworkHelper>().client.newBuilder()
            .callTimeout(timeout.coerceAtLeast(1000L), TimeUnit.MILLISECONDS)
            .build()
        val request = Request.Builder().url(url).apply {
            header("User-Agent", userAgent)
            headers.forEach { (k, v) -> header(k, v) }
        }.build()
        try {
            client.newCall(request).execute().use { res ->
                BrowserResult(
                    responseBody = res.body.string(),
                    statusCode = res.code,
                    error = if (res.isSuccessful) null else "HTTP ${res.code}",
                )
            }
        } catch (e: java.io.IOException) {
            BrowserResult(responseBody = "", statusCode = 0, error = e.message ?: e.javaClass.simpleName)
        }
    }

    /** Plain requests only: no JavaScript rendering. */
    override fun isAvailable(): Boolean = true
}
