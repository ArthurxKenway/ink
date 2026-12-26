package eu.kanade.tachiyomi.network

import app.ink.bridge.BridgeEnv
import android.content.Context
import eu.kanade.tachiyomi.network.interceptor.Adjust
import eu.kanade.tachiyomi.network.interceptor.CloudflareInterceptor
import eu.kanade.tachiyomi.network.interceptor.UncaughtExceptionInterceptor
import eu.kanade.tachiyomi.network.interceptor.UserAgentInterceptor
import okhttp3.Cache
import okhttp3.OkHttpClient
import okhttp3.brotli.BrotliInterceptor
import okhttp3.logging.HttpLoggingInterceptor
import java.io.File
import java.util.concurrent.TimeUnit

/**
 * Same public surface as Aniyomi's NetworkHelper (client, cloudflareClient,
 * defaultUserAgentProvider, cookieJar). One instance per bridge data dir.
 */
class NetworkHelper(context: Context) {

    val cookieJar = AndroidCookieJar(File(context.filesDir, "cookies.json"))

    private val clientBuilder: OkHttpClient.Builder = run {
        val builder = OkHttpClient.Builder()
            .cookieJar(cookieJar)
            .connectTimeout(30, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .callTimeout(2, TimeUnit.MINUTES)
            .cache(Cache(File(context.cacheDir, "network_cache"), 5L * 1024 * 1024))
            .eventListenerFactory(Adjust.listener)
            .addInterceptor(UncaughtExceptionInterceptor())
            .addInterceptor(Adjust.interceptor)
            .addInterceptor(UserAgentInterceptor(::defaultUserAgentProvider))
            .addInterceptor(BrotliInterceptor)

        if (BridgeEnv["INK_BRIDGE_VERBOSE"] != null) {
            builder.addNetworkInterceptor(
                HttpLoggingInterceptor { System.err.println("[http] $it") }.apply {
                    level = HttpLoggingInterceptor.Level.HEADERS
                },
            )
        }
        if (BridgeEnv["INK_BRIDGE_SPLIT_TLS"] == "1") {
            builder.socketFactory(SplitHelloSocketFactory())
            System.err.println("[net] splitting the start of each connection")
        }
        DohProviders.apply(builder, BridgeEnv["INK_BRIDGE_DOH"])
        builder
    }

    val client: OkHttpClient = clientBuilder
        .addInterceptor(CloudflareInterceptor())
        .build()

    @Deprecated("The regular client handles Cloudflare by default")
    @Suppress("UNUSED")
    val cloudflareClient: OkHttpClient = client

    fun defaultUserAgentProvider(): String = userAgent

    companion object {
        @Volatile
        var userAgent: String = BridgeEnv["INK_BRIDGE_USER_AGENT"]?.takeIf { it.isNotBlank() }
            ?: "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:136.0) Gecko/20100101 Firefox/136.0"
    }
}
