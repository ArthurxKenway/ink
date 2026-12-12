package eu.kanade.tachiyomi.network

import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.dnsoverhttps.DnsOverHttps
import java.net.InetAddress

/**
 * DNS-over-HTTPS for every extension request, so DNS-level blocking by the
 * local network or ISP is skipped. Chosen with env INK_BRIDGE_DOH
 * (cloudflare | google); anything else keeps the system resolver.
 */
object DohProviders {
    fun apply(builder: OkHttpClient.Builder, provider: String?) {
        val (url, bootstrap) = when (provider?.trim()?.lowercase()) {
            "cloudflare" -> "https://cloudflare-dns.com/dns-query" to
                listOf("1.1.1.1", "1.0.0.1", "2606:4700:4700::1111", "2606:4700:4700::1001")
            "google" -> "https://dns.google/dns-query" to
                listOf("8.8.8.8", "8.8.4.4", "2001:4860:4860::8888", "2001:4860:4860::8844")
            else -> return
        }
        val doh = DnsOverHttps.Builder()
            .client(builder.build())
            .url(url.toHttpUrl())
            .bootstrapDnsHosts(bootstrap.map { InetAddress.getByName(it) })
            .build()
        builder.dns(doh)
        System.err.println("[dns] using DNS-over-HTTPS: $provider")
    }
}
