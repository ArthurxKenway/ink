package eu.kanade.tachiyomi.network.interceptor

import kotlinx.coroutines.asContextElement
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import okhttp3.Call
import okhttp3.EventListener
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Interceptor
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okio.Buffer
import java.util.Collections
import java.util.WeakHashMap

/**
 * Asks a site for something its extension has no filter for (only videos with English
 * subtitles, say) by changing the requests the extension makes during one call:
 *
 *  - `paths`: a page to read instead of another, e.g. {"en/new": "en/subtitled?sort=new"}.
 *    Parameters the extension set itself win over the ones given here.
 *  - `query`: parameters to add to every other page.
 *  - `search`: fields to add to a search sent as JSON (one with a `searchQuery`).
 *
 * Only requests made inside [using] are changed, so other calls running at the same time
 * (and other sources) never are.
 */
object Adjust {
    private val current = ThreadLocal<JsonObject?>()
    private val calls = Collections.synchronizedMap(WeakHashMap<Call, JsonObject>())

    suspend fun <T> using(rules: JsonObject?, block: suspend () -> T): T =
        if (rules == null) block() else withContext(current.asContextElement(rules)) { block() }

    /** Requests run on other threads than the one that asked, but this is told on that one. */
    val listener = EventListener.Factory { call ->
        current.get()?.let { calls[call] = it }
        EventListener.NONE
    }

    val interceptor = Interceptor { chain ->
        val rules = calls[chain.call()]
        val request = unwrapped(chain.request())
        chain.proceed(if (rules == null) request else adjusted(request, rules))
    }

    private fun JsonObject.texts(key: String): Map<String, String> =
        (this[key] as? JsonObject).orEmpty().mapValues { (it.value as? JsonPrimitive)?.contentOrNull.orEmpty() }

    internal fun adjusted(request: Request, rules: JsonObject): Request {
        if (request.method == "POST") return searching(request, rules)
        if (request.method != "GET") return request
        val url = request.url
        val instead = rules.texts("paths")[url.encodedPath.trim('/')]
        val new = if (instead != null) {
            val to = "${url.scheme}://${url.host}:${url.port}/$instead".toHttpUrl()
            to.newBuilder().apply {
                url.queryParameterNames.forEach { n -> setQueryParameter(n, url.queryParameter(n)) }
            }.build()
        } else {
            url.newBuilder().apply { rules.texts("query").forEach { (n, v) -> setQueryParameter(n, v) } }.build()
        }
        return request.newBuilder().url(new).build()
    }

    /**
     * Some extensions encode what they send to Recombee (a search service) twice, as a text
     * holding the JSON, and it turns every such search down. Send it the JSON itself.
     */
    internal fun unwrapped(request: Request): Request {
        val body = request.body ?: return request
        if (!request.url.host.endsWith(".recombee.com") || body.contentType()?.subtype != "json") return request
        val text = Buffer().also(body::writeTo).readUtf8()
        val inner = runCatching { (Json.parseToJsonElement(text) as? JsonPrimitive)?.takeIf { it.isString }?.content }.getOrNull() ?: return request
        if (runCatching { Json.parseToJsonElement(inner) is JsonObject }.getOrDefault(false).not()) return request
        return request.newBuilder().post(inner.toRequestBody(body.contentType())).build()
    }

    private fun searching(request: Request, rules: JsonObject): Request {
        val add = rules["search"] as? JsonObject ?: return request
        val body = request.body ?: return request
        if (body.contentType()?.subtype != "json") return request
        val sent = runCatching { Json.parseToJsonElement(Buffer().also(body::writeTo).readUtf8()) as? JsonObject }.getOrNull()
        if (sent == null || "searchQuery" !in sent) return request
        return request.newBuilder().post(JsonObject(sent + add).toString().toRequestBody(body.contentType())).build()
    }
}
