// Part of ink-cloudstream, GPL-3.0-or-later (see LICENSE). Written for ink-cloudstream.
package app.ink.cloudstream

import com.lagradost.cloudstream3.app
import com.lagradost.cloudstream3.insecureApp
import okhttp3.Interceptor
import okhttp3.Response
import java.io.IOException
import java.util.concurrent.TimeUnit

/** A site answered with a Cloudflare (or similar) bot check. Ink reports it; it never tries to get past it. */
class BotCheckException(host: String) : IOException("$host is asking for a browser check (Cloudflare)")

object Network {
    /** Configures the plugins' shared clients (`app`, `insecureApp`): timeouts, User-Agent, bot-check detection. */
    fun setUp(userAgent: String?) {
        for (r in listOf(app, insecureApp)) {
            r.baseClient = r.baseClient.newBuilder()
                .connectTimeout(30, TimeUnit.SECONDS)
                .readTimeout(60, TimeUnit.SECONDS)
                .addInterceptor(BotCheck)
                .build()
            if (!userAgent.isNullOrBlank()) r.defaultHeaders = r.defaultHeaders + ("user-agent" to userAgent)
        }
    }

    private object BotCheck : Interceptor {
        override fun intercept(chain: Interceptor.Chain): Response {
            val res = chain.proceed(chain.request())
            if (res.code != 403 && res.code != 503 && res.code != 429) return res
            val mitigated = res.header("cf-mitigated")?.equals("challenge", true) == true
            val cloudflare = res.header("Server")?.startsWith("cloudflare", true) == true
            if (mitigated || (cloudflare && looksLikeChallenge(res))) {
                res.close()
                throw BotCheckException(chain.request().url.host)
            }
            return res
        }

        private fun looksLikeChallenge(res: Response): Boolean {
            val text = runCatching { res.peekBody(64 * 1024).string() }.getOrDefault("")
            return CHALLENGE_MARKERS.any { text.contains(it) }
        }

        private val CHALLENGE_MARKERS = listOf("challenge-platform", "cf-chl-", "Just a moment...", "cf_chl_opt")
    }
}
