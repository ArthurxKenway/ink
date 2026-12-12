package eu.kanade.tachiyomi.network.interceptor

import okhttp3.Interceptor
import okhttp3.Response
import java.io.IOException

/**
 * Aniyomi solves Cloudflare challenges in a WebView. The bridge has none, so it
 * reports the challenge and lets Ink run its own WebView flow, then retry with
 * the cookies Ink sends back.
 */
class CloudflareInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val response = chain.proceed(chain.request())
        if (response.code in ERROR_CODES && response.header("Server") in SERVER_CHECK) {
            val mitigated = response.header("cf-mitigated") == "challenge"
            val looksLikeChallenge = mitigated || runCatching {
                response.peekBody(64L * 1024).string().let { body -> CHALLENGE_MARKERS.any { it in body } }
            }.getOrDefault(false)
            if (looksLikeChallenge) {
                val url = response.request.url.toString()
                response.close()
                throw CloudflareBypassException(url)
            }
        }
        return response
    }

    companion object {
        private val ERROR_CODES = listOf(403, 503)
        private val SERVER_CHECK = arrayOf("cloudflare-nginx", "cloudflare")
        private val CHALLENGE_MARKERS = listOf("cf-browser-verification", "cf_chl_opt", "challenge-platform", "Just a moment...")
    }
}

class CloudflareBypassException(val url: String) : IOException("Cloudflare bot check on $url")
