// Part of ink-cloudstream, GPL-3.0-or-later (see LICENSE). Written for ink-cloudstream.
package app.ink.cloudstream

import app.ink.bridge.spi.AddonException
import app.ink.bridge.spi.AddonHost
import com.lagradost.cloudstream3.AnimeLoadResponse
import com.lagradost.cloudstream3.DubStatus
import com.lagradost.cloudstream3.Episode
import com.lagradost.cloudstream3.EpisodeResponse
import com.lagradost.cloudstream3.ErrorLoadingException
import com.lagradost.cloudstream3.LiveStreamLoadResponse
import com.lagradost.cloudstream3.LoadResponse
import com.lagradost.cloudstream3.MainAPI
import com.lagradost.cloudstream3.MainPageRequest
import com.lagradost.cloudstream3.MovieLoadResponse
import com.lagradost.cloudstream3.SearchResponse
import com.lagradost.cloudstream3.ShowStatus
import com.lagradost.cloudstream3.SubtitleFile
import com.lagradost.cloudstream3.TorrentLoadResponse
import com.lagradost.cloudstream3.TvSeriesLoadResponse
import com.lagradost.cloudstream3.utils.ExtractorLink
import com.lagradost.cloudstream3.utils.ExtractorLinkType
import com.lagradost.cloudstream3.utils.Qualities
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.put
import java.io.IOException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap
import javax.net.ssl.SSLException

/**
 * Answers `/sources/{id}/{op}` for a Cloudstream provider in the shapes Aniyomi sources use,
 * so Ink treats it like any other anime source:
 * main page sections → popular / latest, `search`, `load` → details and episodes,
 * `loadLinks` → videos (with the provider's subtitles on each).
 */
class SourceCalls(private val host: AddonHost) {
    /** `load()` answers, briefly kept: Ink asks for details and then episodes of the same page. */
    private val loads = ConcurrentHashMap<String, Pair<Long, LoadResponse>>()

    fun call(api: MainAPI, method: String, op: String, query: Map<String, String>, body: JsonObject?): JsonElement = try {
        runBlocking(Dispatchers.IO) {
            when ("$method $op") {
                "GET popular" -> mainPage(api, 0, page(query))
                "GET latest" -> {
                    if (!api.hasMainPage || api.mainPage.size < 2) throw AddonException(404, "notfound", "${api.name} has no latest list")
                    mainPage(api, 1, page(query))
                }
                "POST search" -> {
                    val b = body ?: JsonObject(emptyMap())
                    val q = b.str("query") ?: ""
                    val p = (b["page"] as? JsonPrimitive)?.intOrNull?.coerceAtLeast(1) ?: 1
                    if (q.isBlank()) {
                        // Ink browses with an empty query; Cloudstream's equivalent is the main page.
                        if (api.hasMainPage) mainPage(api, 0, p) else page(emptyList(), false)
                    } else {
                        val r = timed(api.searchTimeoutMs, "search") { api.search(q, p) }
                        page(r?.items ?: emptyList(), r?.hasNext == true)
                    }
                }
                "GET filters", "GET preferences" -> JsonArray(emptyList())
                "POST preferences" -> throw AddonException(404, "notfound", "${api.name} has no settings Ink can show")
                "POST details" -> details(api, body.required())
                "POST episodes" -> episodes(api, body.required())
                "POST videos" -> videos(api, body.required())
                else -> throw AddonException(404, "notfound", "No route for $method /sources/…/$op")
            }
        }
    } catch (e: Throwable) {
        throw toAddonError(api, e)
    }

    // ------------------------------------------------------------ catalogue

    private suspend fun mainPage(api: MainAPI, index: Int, page: Int): JsonObject {
        if (!api.hasMainPage) return page(emptyList(), false)
        val section = api.mainPage.getOrNull(index) ?: throw AddonException(404, "notfound", "${api.name} has no such list")
        val r = timed(api.getMainPageTimeoutMs, "main page") {
            api.getMainPage(page, MainPageRequest(section.name, section.data, section.horizontalImages))
        }
        val items = r?.items?.flatMap { it.list }?.distinctBy { it.url } ?: emptyList()
        return page(items, r?.hasNext == true && items.isNotEmpty())
    }

    private fun page(items: List<SearchResponse>, hasNext: Boolean) = buildJsonObject {
        put("animes", JsonArray(items.map { it.toJson() }))
        put("hasNextPage", hasNext)
    }

    private fun SearchResponse.toJson() = buildJsonObject {
        put("url", url)
        put("title", name)
        put("thumbnail_url", posterUrl)
        put("initialized", false)
        type?.let { put("cs_type", it.name) }
    }

    // ------------------------------------------------------------ details & episodes

    private suspend fun load(api: MainAPI, url: String): LoadResponse {
        val now = System.currentTimeMillis()
        loads.entries.removeIf { now - it.value.first > CACHE_MS }
        loads["${api.name}\u0000$url"]?.let { return it.second }
        val r = timed(api.loadTimeoutMs, "load") { api.load(url) }
            ?: throw AddonException(404, "notfound", "${api.name} found nothing at $url")
        loads["${api.name}\u0000$url"] = now to r
        return r
    }

    private suspend fun details(api: MainAPI, body: JsonObject): JsonObject {
        val url = body.str("url") ?: throw AddonException(400, "internal", "url is required")
        val r = load(api, url)
        val plot = listOfNotNull(
            r.plot?.trim()?.takeIf { it.isNotEmpty() },
            listOfNotNull(r.year?.toString(), r.duration?.let { "$it min" }, r.contentRating).joinToString(" · ").takeIf { it.isNotEmpty() },
        ).joinToString("\n\n")
        return buildJsonObject {
            put("url", url)
            put("title", r.name)
            put("description", plot.ifEmpty { null })
            put("genre", r.tags?.joinToString(", "))
            put("author", null as String?)
            put("artist", r.actors?.take(6)?.joinToString(", ") { it.actor.name }?.ifEmpty { null })
            put(
                "status",
                when ((r as? EpisodeResponse)?.showStatus) {
                    ShowStatus.Ongoing -> 1
                    ShowStatus.Completed -> 2
                    null -> 0
                },
            )
            put("thumbnail_url", r.posterUrl ?: body.str("thumbnail_url"))
            put("background_url", r.backgroundPosterUrl)
            put("initialized", true)
            put("cs_type", r.type.name)
        }
    }

    /** Newest first, like Aniyomi; Ink reverses them into watching order. */
    private suspend fun episodes(api: MainAPI, body: JsonObject): JsonArray {
        val url = body.str("url") ?: throw AddonException(400, "internal", "url is required")
        val r = load(api, url)
        val list: List<JsonObject> = when (r) {
            is MovieLoadResponse -> listOf(single(r.dataUrl, r.name))
            is LiveStreamLoadResponse -> listOf(single(r.dataUrl, r.name))
            is TvSeriesLoadResponse -> seriesEpisodes(r.episodes, null)
            is AnimeLoadResponse -> {
                val groups = r.episodes.filterValues { it.isNotEmpty() }
                val order = listOf(DubStatus.Subbed, DubStatus.Dubbed, DubStatus.None)
                groups.keys.sortedBy { order.indexOf(it) }.flatMap { status ->
                    seriesEpisodes(groups.getValue(status), if (groups.size > 1) dubLabel(status) else null)
                }
            }
            is TorrentLoadResponse -> throw AddonException(501, "internal", "${api.name} offers torrents, which Ink can't play")
            else -> throw AddonException(501, "internal", "${api.name} returned a ${r.javaClass.simpleName}, which Ink can't show")
        }
        return JsonArray(list.reversed())
    }

    private fun single(data: String, name: String) = buildJsonObject {
        put("url", data)
        put("name", name)
        put("episode_number", 1f)
        put("date_upload", 0L)
    }

    private fun seriesEpisodes(eps: List<Episode>, label: String?): List<JsonObject> {
        val seasons = eps.mapNotNull { it.season }.distinct()
        val multiSeason = seasons.size > 1
        return eps.mapIndexed { i, e ->
            val number = e.episode ?: (i + 1)
            val prefix = buildString {
                if (label != null) append("$label · ")
                if (multiSeason || (e.season != null && e.season != 1)) append("S${e.season ?: 1} ")
                append("E$number")
            }
            buildJsonObject {
                put("url", e.data)
                put("name", e.name?.trim()?.takeIf { it.isNotEmpty() && it != "Episode $number" }?.let { "$prefix · $it" } ?: prefix)
                // Ink numbers episodes for progress; across seasons, the running count keeps them apart.
                put("episode_number", if (multiSeason || label != null) (i + 1).toFloat() else number.toFloat())
                put("date_upload", e.date ?: 0L)
                put("summary", e.description)
                put("preview_url", e.posterUrl)
                put("scanlator", label)
            }
        }
    }

    private fun dubLabel(s: DubStatus) = when (s) {
        DubStatus.Subbed -> "Sub"
        DubStatus.Dubbed -> "Dub"
        DubStatus.None -> "Other"
    }

    // ------------------------------------------------------------ videos

    private suspend fun videos(api: MainAPI, body: JsonObject): JsonArray {
        val data = body.str("url") ?: throw AddonException(400, "internal", "url is required")
        val links = Collections.synchronizedList(mutableListOf<ExtractorLink>())
        val subs = Collections.synchronizedList(mutableListOf<SubtitleFile>())
        val ok = try {
            timed(api.loadLinksTimeoutMs ?: LINKS_TIMEOUT_MS, "loadLinks") {
                api.loadLinks(data, false, { subs.add(it) }, { links.add(it) })
            }
        } catch (e: AddonException) {
            // A slow hoster shouldn't throw away the links the others already found.
            if (e.kind == "network" && links.isNotEmpty()) true else throw e
        }
        val playable = synchronized(links) { links.toList() }
            .filter { it.type != ExtractorLinkType.TORRENT && it.type != ExtractorLinkType.MAGNET }
            .distinctBy { it.url }
            .sortedByDescending { it.quality }
        if (playable.isEmpty()) {
            if (synchronized(links) { links.isNotEmpty() }) throw AddonException(501, "internal", "${api.name} only found torrent links, which Ink can't play")
            throw AddonException(404, "notfound", if (ok) "${api.name} found no videos" else "${api.name} could not load the videos")
        }
        val subtitleTracks = synchronized(subs) { subs.toList() }.distinctBy { it.url }.map { s ->
            buildJsonObject {
                put("url", s.url)
                put("lang", s.lang)
            }
        }
        return JsonArray(playable.map { it.toJson(subtitleTracks) })
    }

    private fun ExtractorLink.toJson(subtitles: List<JsonObject>) = buildJsonObject {
        val q = qualityLabel(quality)
        put("url", url)
        put("quality", listOf(name, q).filter { it.isNotBlank() }.distinct().joinToString(" · "))
        put("videoUrl", url)
        val h = LinkedHashMap<String, String>()
        if (referer.isNotBlank()) h["Referer"] = referer
        headers.forEach { (k, v) ->
            h.keys.firstOrNull { it.equals(k, ignoreCase = true) }?.let { h.remove(it) }
            h[k] = v
        }
        put("headers", JsonObject(h.mapValues { JsonPrimitive(it.value) }))
        put("subtitleTracks", JsonArray(subtitles))
        put(
            "audioTracks",
            buildJsonArray {
                audioTracks.forEach { a -> add(buildJsonObject { put("url", a.url); put("lang", "") }) }
            },
        )
        if (quality > 0 && quality != Qualities.Unknown.value) put("resolution", quality)
        put("hoster", source)
        put("cs_link_type", type.name)
    }

    private fun qualityLabel(q: Int): String = when {
        q == Qualities.Unknown.value || q <= 0 -> ""
        q == Qualities.P2160.value -> "4K"
        else -> "${q}p"
    }

    // ------------------------------------------------------------ helpers

    private fun page(query: Map<String, String>) = query["page"]?.toIntOrNull()?.coerceAtLeast(1) ?: 1

    private fun JsonObject?.required(): JsonObject = this ?: throw AddonException(400, "internal", "Request body is required")

    private suspend fun <T> timed(ms: Long?, what: String, f: suspend () -> T): T = try {
        withTimeout(ms ?: DEFAULT_TIMEOUT_MS) { f() }
    } catch (e: TimeoutCancellationException) {
        throw AddonException(502, "network", "The source took too long ($what)")
    }

    private fun toAddonError(api: MainAPI, t: Throwable): AddonException {
        var c: Throwable? = t
        var depth = 0
        while (c != null && depth++ < 12) {
            when (c) {
                is AddonException -> return c
                is BotCheckException -> return AddonException(502, "cloudflare", c.message ?: "Bot check", t)
                is NotImplementedError -> return AddonException(501, "internal", "${api.name} doesn't support that", t)
                is ErrorLoadingException -> return AddonException(500, "parse", c.message?.takeIf { it.isNotBlank() } ?: "${api.name} could not read the site", t)
                is UnknownHostException -> return AddonException(502, "network", "Cannot reach ${c.message}", t)
                is SocketTimeoutException -> return AddonException(502, "network", "The site timed out", t)
                is SSLException -> return AddonException(502, "network", "TLS error: ${c.message}", t)
                is IOException -> if (c.cause == null || c.cause === c) return AddonException(502, "network", c.message ?: c.javaClass.simpleName, t)
                is LinkageError -> return AddonException(500, "internal", "${api.name} ${describe(c)}", t)
            }
            c = if (c.cause === c) null else c.cause
        }
        val root = rootCause(t)
        host.log("cloudstream: ${api.name}: $root")
        if (System.getenv("INK_BRIDGE_VERBOSE") != null) t.printStackTrace()
        return when (root) {
            is NullPointerException, is IndexOutOfBoundsException, is NumberFormatException,
            is IllegalStateException, is NoSuchElementException, is ClassCastException,
            -> AddonException(500, "parse", "${api.name} could not read the site (${root.javaClass.simpleName}: ${root.message})", t)
            else -> AddonException(500, "internal", "${root.javaClass.simpleName}: ${root.message}", t)
        }
    }

    companion object {
        private const val CACHE_MS = 5 * 60_000L
        private const val DEFAULT_TIMEOUT_MS = 60_000L
        private const val LINKS_TIMEOUT_MS = 90_000L
    }
}
