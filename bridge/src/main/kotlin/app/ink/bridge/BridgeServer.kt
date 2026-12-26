package app.ink.bridge

import app.ink.bridge.compat.AndroidHost
import app.ink.bridge.shosetsu.ShosetsuExtension
import app.ink.bridge.shosetsu.ShosetsuManager
import eu.kanade.tachiyomi.network.interceptor.Adjust
import com.sun.net.httpserver.HttpExchange
import com.sun.net.httpserver.HttpServer
import eu.kanade.tachiyomi.animesource.AnimeCatalogueSource
import eu.kanade.tachiyomi.animesource.ConfigurableAnimeSource
import eu.kanade.tachiyomi.animesource.model.FetchType
import eu.kanade.tachiyomi.animesource.model.SAnime
import eu.kanade.tachiyomi.animesource.model.SEpisode
import eu.kanade.tachiyomi.animesource.model.Video
import eu.kanade.tachiyomi.animesource.online.AnimeHttpSource
import eu.kanade.tachiyomi.animesource.online.ParsedAnimeHttpSource
import eu.kanade.tachiyomi.network.HttpException
import eu.kanade.tachiyomi.source.Source as MangaSource
import eu.kanade.tachiyomi.network.interceptor.CloudflareBypassException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.put
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.SocketTimeoutException
import java.net.URLDecoder
import java.net.UnknownHostException
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import javax.net.ssl.SSLException

/** An error with the status and `kind` the API reports to Ink. */
class BridgeError(val status: Int, val kind: String, message: String) : Exception(message)

class BridgeServer(
    private val extensions: ExtensionManager,
    private val shosetsu: ShosetsuManager,
    token: String,
    private val port: Int,
) {
    private val tokenBytes = token.toByteArray(StandardCharsets.UTF_8)
    private val json = Json { encodeDefaults = true }
    private var server: HttpServer? = null

    fun start(): String {
        val threads = AtomicInteger()
        val s = HttpServer.create(InetSocketAddress(InetAddress.getByName("127.0.0.1"), port), 64)
        s.executor = Executors.newFixedThreadPool(16) { r ->
            Thread(r, "bridge-http-${threads.incrementAndGet()}").apply { isDaemon = true }
        }
        s.createContext("/") { ex -> handle(ex) }
        s.start()
        server = s
        return "http://127.0.0.1:${s.address.port}"
    }

    fun stop() {
        server?.stop(0)
    }

    private fun handle(ex: HttpExchange) {
        try {
            val given = ex.requestHeaders.getFirst("X-Ink-Token")?.toByteArray(StandardCharsets.UTF_8)
            if (given == null || !MessageDigest.isEqual(given, tokenBytes)) {
                throw BridgeError(401, "internal", "Missing or wrong X-Ink-Token")
            }
            // A manga page's picture goes back as the image itself, not JSON.
            val parts = ex.requestURI.path.trim('/').split('/')
            if (parts.size == 3 && parts[0] == "manga" && parts[2] == "image" && ex.requestMethod.equals("POST", true)) {
                val id = parts[1].toLongOrNull() ?: throw BridgeError(404, "notfound", "Bad source id ${parts[1]}")
                val source = extensions.mangaSource(id) ?: throw BridgeError(404, "notfound", "No installed manga source with id $id")
                mangaImage(ex, source)
                return
            }
            val result = route(ex)
            send(ex, 200, result)
        } catch (t: Throwable) {
            val err = toBridgeError(t)
            if (err.status >= 500) {
                System.err.println("[ink-bridge] ${ex.requestMethod} ${ex.requestURI.path} -> ${err.kind}: ${err.message}")
                if (BridgeEnv["INK_BRIDGE_VERBOSE"] != null) t.printStackTrace()
            }
            send(
                ex,
                err.status,
                buildJsonObject {
                    put("error", err.message ?: "error")
                    put("kind", err.kind)
                },
            )
        } finally {
            ex.close()
        }
    }

    private fun send(ex: HttpExchange, status: Int, body: JsonElement) {
        val bytes = json.encodeToString(JsonElement.serializer(), body).toByteArray(StandardCharsets.UTF_8)
        ex.responseHeaders.set("Content-Type", "application/json; charset=utf-8")
        ex.sendResponseHeaders(status, bytes.size.toLong())
        ex.responseBody.use { it.write(bytes) }
    }

    private fun body(ex: HttpExchange): JsonElement {
        val text = ex.requestBody.readBytes().toString(StandardCharsets.UTF_8)
        if (text.isBlank()) throw BridgeError(400, "internal", "Request body is required")
        return try {
            Json.parseToJsonElement(text)
        } catch (e: SerializationException) {
            throw BridgeError(400, "internal", "Body is not JSON: ${e.message}")
        }
    }

    private fun bodyObject(ex: HttpExchange): JsonObject =
        body(ex) as? JsonObject ?: throw BridgeError(400, "internal", "Body must be a JSON object")

    private fun query(ex: HttpExchange): Map<String, String> =
        ex.requestURI.rawQuery?.split('&')?.filter { it.isNotEmpty() }?.associate {
        // By name: the Charset versions of these need Android 13.
            val k = it.substringBefore('=')
            val v = it.substringAfter('=', "")
            URLDecoder.decode(k, "UTF-8") to URLDecoder.decode(v, "UTF-8")
        } ?: emptyMap()

    private fun route(ex: HttpExchange): JsonElement {
        val method = ex.requestMethod.uppercase()
        val parts = ex.requestURI.path.trim('/').split('/').filter { it.isNotEmpty() }
            .map { URLDecoder.decode(it, "UTF-8") }

        return when {
            parts == listOf("health") && method == "GET" -> buildJsonObject {
                put("version", BRIDGE_VERSION)
                put("extensionsLib", EXTENSIONS_LIB)
                put("shosetsu", true)
                put("addons", Addons.healthJson())
            }

            parts == listOf("extensions") && method == "GET" ->
                JsonArray(extensions.extensions().map { it.toJson() } + Addons.extensionsJson())

            parts == listOf("extensions", "install") && method == "POST" -> {
                val b = bodyObject(ex)
                // Extensions of another kind ("type": an add-on's id) go to that add-on.
                (b["type"] as? JsonPrimitive)?.contentOrNull?.takeIf { it != "aniyomi" && it != "mihon" }?.let { type ->
                    val addon = Addons.byType(type)
                        ?: throw BridgeError(501, "internal", "Installing $type extensions needs the $type add-on for ink-bridge, which is not installed")
                    return Addons.call { addon.install(b.toString()) }
                }
                val apkUrl = (b["apkUrl"] as? JsonPrimitive)?.contentOrNull
                    ?: throw BridgeError(400, "internal", "apkUrl is required")
                val pkg = (b["pkg"] as? JsonPrimitive)?.contentOrNull
                val iconUrl = (b["iconUrl"] as? JsonPrimitive)?.contentOrNull
                extensions.install(pkg, apkUrl, iconUrl).toJson()
            }

            parts.size == 2 && parts[0] == "extensions" && method == "DELETE" -> {
                if (!extensions.uninstall(parts[1]) && Addons.all.none { it.uninstall(parts[1]) }) {
                    throw BridgeError(404, "notfound", "${parts[1]} is not installed")
                }
                JsonObject(emptyMap())
            }

            parts.size == 3 && parts[0] == "sources" -> {
                val id = parts[1].toLongOrNull() ?: throw BridgeError(404, "notfound", "Bad source id ${parts[1]}")
                val source = extensions.source(id)
                if (source == null) {
                    val addon = Addons.forSource(id) ?: throw BridgeError(404, "notfound", "No installed source with id $id")
                    val text = if (method == "GET") null else ex.requestBody.readBytes().toString(StandardCharsets.UTF_8)
                    return Addons.call { addon.sourceCall(id, method, parts[2], query(ex), text) }
                }
                sourceCall(source, method, parts[2], ex)
            }

            parts.size == 3 && parts[0] == "manga" -> {
                val id = parts[1].toLongOrNull() ?: throw BridgeError(404, "notfound", "Bad source id ${parts[1]}")
                val source = extensions.mangaSource(id) ?: throw BridgeError(404, "notfound", "No installed manga source with id $id")
                mangaCall(source, method, parts[2], ex)
            }

            parts.size == 3 && parts[0] == "novel" -> {
                val id = parts[1].toLongOrNull() ?: throw BridgeError(404, "notfound", "Bad source id ${parts[1]}")
                val source = extensions.novelSource(id) ?: throw BridgeError(404, "notfound", "No installed novel source with id $id")
                novelCall(source, method, parts[2], ex)
            }

            // --- Shosetsu novel extensions (Lua)
            parts == listOf("shosetsu") && method == "GET" -> JsonArray(shosetsu.list())

            parts == listOf("shosetsu", "install") && method == "POST" -> {
                val b = bodyObject(ex)
                fun s(k: String) = (b[k] as? JsonPrimitive)?.contentOrNull
                shosetsu.install(
                    id = (b["id"] as? JsonPrimitive)?.intOrNull ?: throw BridgeError(400, "internal", "id is required"),
                    name = s("name") ?: "Extension",
                    lang = s("lang") ?: "",
                    version = s("version") ?: "0",
                    scriptUrl = s("scriptUrl") ?: throw BridgeError(400, "internal", "scriptUrl is required"),
                    repoUrl = s("repoUrl") ?: throw BridgeError(400, "internal", "repoUrl is required"),
                    iconUrl = s("iconUrl"),
                    md5 = s("md5"),
                )
            }

            parts.size == 2 && parts[0] == "shosetsu" && method == "DELETE" -> {
                val id = parts[1].toIntOrNull() ?: throw BridgeError(404, "notfound", "Bad extension id ${parts[1]}")
                if (!shosetsu.uninstall(id)) throw BridgeError(404, "notfound", "Shosetsu extension $id is not installed")
                JsonObject(emptyMap())
            }

            parts.size == 3 && parts[0] == "shosetsu" -> {
                val id = parts[1].toIntOrNull() ?: throw BridgeError(404, "notfound", "Bad extension id ${parts[1]}")
                shosetsuCall(shosetsu.extension(id), method, parts[2], ex)
            }

            else -> throw BridgeError(404, "notfound", "No route for $method ${ex.requestURI.path}")
        }
    }

    // ------------------------------------------------------------ novels (Shosetsu extensions)

    private fun shosetsuCall(ext: ShosetsuExtension, method: String, op: String, ex: HttpExchange): JsonElement {
        fun link(): String = (bodyObject(ex)["link"] as? JsonPrimitive)?.contentOrNull
            ?: throw BridgeError(400, "internal", "link is required")
        return when ("$method $op") {
            "GET info" -> ext.infoJson()
            "GET popular" -> ext.popular(page(ex))
            "GET latest" -> ext.latest(page(ex))
            "POST search" -> {
                val b = bodyObject(ex)
                ext.search(
                    (b["query"] as? JsonPrimitive)?.contentOrNull ?: "",
                    (b["page"] as? JsonPrimitive)?.intOrNull?.coerceAtLeast(1) ?: 1,
                    b["filters"] as? JsonArray,
                )
            }
            "GET filters" -> ext.filtersJson()
            "POST details" -> ext.details(link())
            "POST passage" -> buildJsonObject { put("html", ext.passage(link())) }
            else -> throw BridgeError(404, "notfound", "No route for $method /shosetsu/${ext.meta.id}/$op")
        }
    }

    // ------------------------------------------------------------ novels (IReader sources)

    private fun novelCall(source: ireader.core.source.Source, method: String, op: String, ex: HttpExchange): JsonElement =
        runBlocking(Dispatchers.IO) {
            val catalog = source as? ireader.core.source.CatalogSource
            when ("$method $op") {
                // IReader lists through "listings" (popular, latest, ...); the first one is the default.
                "GET popular" -> {
                    val c = catalog ?: throw BridgeError(501, "internal", "${source.name} has no catalog")
                    c.getMangaList(c.getListings().firstOrNull(), page(ex)).toJson()
                }

                "GET latest" -> {
                    val c = catalog ?: throw BridgeError(501, "internal", "${source.name} has no catalog")
                    val listing = c.getListings().getOrNull(1) ?: throw BridgeError(404, "notfound", "${source.name} has no latest list")
                    c.getMangaList(listing, page(ex)).toJson()
                }

                "POST search" -> {
                    val c = catalog ?: throw BridgeError(501, "internal", "${source.name} cannot search")
                    val b = bodyObject(ex)
                    val q = (b["query"] as? JsonPrimitive)?.contentOrNull ?: ""
                    val p = (b["page"] as? JsonPrimitive)?.intOrNull?.coerceAtLeast(1) ?: 1
                    val filters = c.getFilters()
                    (b["filters"] as? JsonArray)?.let { filters.applyNovelJson(it) }
                    if (q.isNotBlank() && !filters.setQuery(q)) {
                        if (filters.isEmpty()) throw BridgeError(501, "internal", "${source.name} cannot search")
                        filters.filterIsInstance<ireader.core.source.model.Filter.Text>().firstOrNull()?.value = q
                    }
                    c.getMangaList(filters, p).toJson()
                }

                "GET filters" -> (catalog?.getFilters() ?: emptyList()).toNovelFiltersJson()

                "POST details" -> {
                    val input = bodyObject(ex).toMangaInfo()
                    val d = source.getMangaDetails(input, emptyList())
                    // Detail parsers often leave fields empty; keep what the list gave.
                    d.copy(
                        key = d.key.ifBlank { input.key },
                        title = d.title.ifBlank { input.title },
                        cover = d.cover.ifBlank { input.cover },
                    ).toJson()
                }

                "POST chapters" -> {
                    val novel = bodyObject(ex).toMangaInfo()
                    JsonArray(source.getChapterList(novel, emptyList()).map { it.toJson() })
                }

                "POST content" -> {
                    val chapter = bodyObject(ex).toChapterInfo()
                    buildJsonObject { put("html", chapterHtml(source, source.getPageList(chapter, emptyList()))) }
                }

                "GET preferences" -> JsonArray(emptyList())

                else -> throw BridgeError(404, "notfound", "No route for $method /novel/${source.id}/$op")
            }
        }

    // ------------------------------------------------------------ manga (Mihon sources)

    @Suppress("DEPRECATION")
    private fun mangaCall(source: MangaSource, method: String, op: String, ex: HttpExchange): JsonElement =
        runBlocking(Dispatchers.IO) {
            when ("$method $op") {
                "GET popular" -> source.getPopularManga(page(ex)).toJson()

                "GET latest" -> {
                    if (!source.supportsLatest) throw BridgeError(404, "notfound", "${source.name} has no latest list")
                    source.getLatestUpdates(page(ex)).toJson()
                }

                "POST search" -> {
                    val b = bodyObject(ex)
                    val q = (b["query"] as? JsonPrimitive)?.contentOrNull ?: ""
                    val p = (b["page"] as? JsonPrimitive)?.intOrNull?.coerceAtLeast(1) ?: 1
                    val filters = source.getFilterList()
                    (b["filters"] as? JsonArray)?.let { filters.applyJson(it) }
                    source.getSearchManga(p, q, filters).toJson()
                }

                "GET filters" -> source.getFilterList().toJson()

                "POST details" -> {
                    val input = bodyObject(ex).toSManga()
                    val result = source.getMangaUpdate(input, emptyList(), fetchDetails = true, fetchChapters = false).manga()
                    // Detail parsers often leave url/title unset; Mihon keeps the caller's values.
                    if (runCatching { result.url }.getOrNull().isNullOrBlank()) result.url = input.url
                    if (runCatching { result.title }.getOrNull().isNullOrBlank()) result.title = input.title
                    if (result.thumbnail_url == null) result.thumbnail_url = input.thumbnail_url
                    if (result.memo.isEmpty() && input.memo.isNotEmpty()) result.memo = input.memo
                    result.initialized = true
                    result.toJson()
                }

                "POST episodes", "POST chapters" -> {
                    val manga = bodyObject(ex).toSManga()
                    val chapters = source.getMangaUpdate(manga, emptyList(), fetchDetails = false, fetchChapters = true).chapters()
                    if (source is eu.kanade.tachiyomi.source.online.HttpSource) chapters.forEach { source.prepareNewChapter(it, manga) }
                    JsonArray(chapters.map { it.toJson() })
                }

                "POST pages" -> {
                    val chapter = bodyObject(ex).toSChapter()
                    val pages = source.getPageList(chapter)
                    JsonArray(pages.mapIndexed { i, p -> p.toJson(i) })
                }

                "GET preferences" -> JsonArray(mangaPreferenceScreen(source).preferences.filter { it.key != null }.map { it.toJson() })

                "POST preferences" -> {
                    val b = bodyObject(ex)
                    val key = (b["key"] as? JsonPrimitive)?.contentOrNull ?: throw BridgeError(400, "internal", "key is required")
                    val value = b["value"] ?: throw BridgeError(400, "internal", "value is required")
                    val pref = mangaPreferenceScreen(source).findPreference<androidx.preference.Preference>(key)
                        ?: throw BridgeError(404, "notfound", "${source.name} has no setting $key")
                    if (!pref.applyJsonValue(value)) throw BridgeError(400, "internal", "${source.name} rejected that value")
                    JsonObject(emptyMap())
                }

                else -> throw BridgeError(404, "notfound", "No route for $method /manga/${source.id}/$op")
            }
        }

    /** One page's picture, through the source's own client (some sources unscramble images there). */
    private fun mangaImage(ex: HttpExchange, source: MangaSource) {
        val http = source as? eu.kanade.tachiyomi.source.online.HttpSource
            ?: throw BridgeError(501, "internal", "${source.name} does not serve images")
        val page = bodyObject(ex).toPage()
        runBlocking(Dispatchers.IO) {
            if (page.imageUrl.isNullOrBlank()) page.imageUrl = http.getImageUrl(page)
            http.getImage(page).use { res ->
                val bytes = res.body.bytes()
                ex.responseHeaders.set("Content-Type", res.header("Content-Type") ?: "image/jpeg")
                ex.responseHeaders.set("Cache-Control", "max-age=86400")
                ex.sendResponseHeaders(200, bytes.size.toLong())
                ex.responseBody.use { it.write(bytes) }
            }
        }
    }

    private fun mangaPreferenceScreen(source: MangaSource): androidx.preference.PreferenceScreen {
        if (source !is eu.kanade.tachiyomi.source.ConfigurableSource) return androidx.preference.PreferenceScreen(AndroidHost.application(), null)
        val screen = androidx.preference.PreferenceScreen(AndroidHost.application(), source.getSourcePreferences())
        source.setupPreferenceScreen(screen)
        return screen
    }

    private fun page(ex: HttpExchange): Int = query(ex)["page"]?.toIntOrNull()?.coerceAtLeast(1) ?: 1

    private fun sourceCall(source: AnimeCatalogueSource, method: String, op: String, ex: HttpExchange): JsonElement =
        runBlocking(Dispatchers.IO) {
            when ("$method $op") {
                "GET popular" -> source.getPopularAnime(page(ex)).toJson()

                // The same lists, with what Ink asks the site for on top (see Adjust).
                "POST popular", "POST latest" -> {
                    val b = bodyObject(ex)
                    val p = (b["page"] as? JsonPrimitive)?.intOrNull?.coerceAtLeast(1) ?: 1
                    if (op == "latest" && !source.supportsLatest) throw BridgeError(404, "notfound", "${source.name} has no latest list")
                    Adjust.using(b["adjust"] as? JsonObject) {
                        if (op == "latest") source.getLatestUpdates(p) else source.getPopularAnime(p)
                    }.toJson()
                }

                "GET latest" -> {
                    if (!source.supportsLatest) throw BridgeError(404, "notfound", "${source.name} has no latest list")
                    source.getLatestUpdates(page(ex)).toJson()
                }

                "POST search" -> {
                    val b = bodyObject(ex)
                    val q = (b["query"] as? JsonPrimitive)?.contentOrNull ?: ""
                    val p = (b["page"] as? JsonPrimitive)?.intOrNull?.coerceAtLeast(1) ?: 1
                    val filters = source.getFilterList()
                    (b["filters"] as? JsonArray)?.let { filters.applyJson(it) }
                    Adjust.using(b["adjust"] as? JsonObject) { source.getSearchAnime(p, q, filters) }.toJson()
                }

                "GET filters" -> source.getFilterList().toJson()

                "POST details" -> {
                    val input = bodyObject(ex).toSAnime()
                    val result = details(source, input)
                    // Detail parsers often leave url/title unset; Aniyomi keeps the caller's values.
                    if (runCatching { result.url }.getOrNull().isNullOrBlank()) result.url = input.url
                    if (runCatching { result.title }.getOrNull().isNullOrBlank()) result.title = input.title
                    if (result.thumbnail_url == null) result.thumbnail_url = input.thumbnail_url
                    if (result.memo.isEmpty() && input.memo.isNotEmpty()) result.memo = input.memo
                    result.initialized = true
                    result.toJson()
                }

                "POST episodes" -> {
                    val anime = bodyObject(ex).toSAnime()
                    if (anime.fetch_type == FetchType.Seasons) {
                        throw BridgeError(500, "internal", "${source.name} lists this entry by seasons, which Ink does not support yet")
                    }
                    JsonArray(episodes(source, anime).map { it.toJson() })
                }

                "POST videos" -> {
                    val episode = bodyObject(ex).toSEpisode()
                    videos(source, episode)
                }

                "GET preferences" -> JsonArray(preferenceScreen(source).preferences.filter { it.key != null }.map { it.toJson() })

                "POST preferences" -> {
                    val b = bodyObject(ex)
                    val key = (b["key"] as? JsonPrimitive)?.contentOrNull ?: throw BridgeError(400, "internal", "key is required")
                    val value = b["value"] ?: throw BridgeError(400, "internal", "value is required")
                    val pref = preferenceScreen(source).findPreference<androidx.preference.Preference>(key)
                        ?: throw BridgeError(404, "notfound", "${source.name} has no setting $key")
                    if (!pref.applyJsonValue(value)) throw BridgeError(400, "internal", "${source.name} rejected that value")
                    JsonObject(emptyMap())
                }

                else -> throw BridgeError(404, "notfound", "No route for $method /sources/${source.id}/$op")
            }
        }

    // ------------------------------------------------------------ source operations

    private suspend fun details(source: AnimeCatalogueSource, anime: SAnime): SAnime =
        if (overrides(source, "getAnimeEpisodeUpdate")) {
            source.getAnimeEpisodeUpdate(anime, emptyList(), fetchDetails = true, fetchEpisodes = false).anime
        } else {
            @Suppress("DEPRECATION")
            source.getAnimeDetails(anime)
        }

    private suspend fun episodes(source: AnimeCatalogueSource, anime: SAnime): List<SEpisode> =
        if (overrides(source, "getAnimeEpisodeUpdate")) {
            source.getAnimeEpisodeUpdate(anime, emptyList(), fetchDetails = false, fetchEpisodes = true).episodes
        } else {
            @Suppress("DEPRECATION")
            source.getEpisodeList(anime)
        }

    /**
     * Aniyomi's playback flow: hosters (ext-lib 16+) or the plain video list, then
     * lazy resolution (resolveVideo / legacy getVideoUrl), then the source's sort.
     * Each video gets the source's headers merged in so Ink can hand it to mpv.
     */
    private suspend fun videos(source: AnimeCatalogueSource, episode: SEpisode): JsonArray {
        val http = source as? AnimeHttpSource
        val useHosters = overrides(source, "getHosterList") || overrides(source, "hosterListParse")

        val collected: List<Pair<Video, String?>> = if (useHosters) {
            var hosters = source.getHosterList(episode)
            if (http != null) hosters = with(http) { hosters.sortHosters() }
            coroutineScope {
                hosters.map { h ->
                    async {
                        val list = h.videoList ?: try {
                            source.getVideoList(h)
                        } catch (e: Exception) {
                            System.err.println("[ink-bridge] hoster ${h.hosterName} failed: ${rootCause(e)}")
                            emptyList()
                        }
                        list.map { it to h.hosterName }
                    }
                }.awaitAll().flatten()
            }
        } else {
            @Suppress("DEPRECATION")
            source.getVideoList(episode).map { it to null }
        }

        val resolved: List<Pair<Video, String?>> = if (http == null) {
            collected
        } else {
            val resolves = overrides(http, "resolveVideo")
            val gate = Semaphore(6)
            coroutineScope {
                collected.map { (video, hoster) ->
                    async {
                        gate.withPermit {
                            try {
                                var v: Video? = video
                                if (resolves) v = http.resolveVideo(video)
                                if (v != null && (v.videoUrl.isBlank() || v.videoUrl == "null")) {
                                    v.videoUrl = http.getVideoUrl(v)
                                }
                                v?.let { it to hoster }
                            } catch (e: Exception) {
                                System.err.println("[ink-bridge] could not resolve ${video.videoTitle}: ${rootCause(e)}")
                                null
                            }
                        }
                    }
                }.awaitAll().filterNotNull()
            }
        }

        val hosterOf = java.util.IdentityHashMap<Video, String?>().apply { resolved.forEach { (v, h) -> put(v, h) } }
        val sorted = if (http != null) with(http) { resolved.map { it.first }.sortVideos() } else resolved.map { it.first }
        val headers = http?.headers
        return JsonArray(
            sorted.filter { it.videoUrl.isNotBlank() && it.videoUrl != "null" }
                .map { it.toJson(headers, hosterOf[it]) },
        )
    }

    private fun preferenceScreen(source: AnimeCatalogueSource): androidx.preference.PreferenceScreen {
        if (source !is ConfigurableAnimeSource) return androidx.preference.PreferenceScreen(AndroidHost.application(), null)
        val screen = androidx.preference.PreferenceScreen(AndroidHost.application(), source.getSourcePreferences())
        source.setupPreferenceScreen(screen)
        return screen
    }

    /** True when the extension's own classes (not the bridge's base classes) define [name]. */
    private fun overrides(source: Any, name: String): Boolean {
        var c: Class<*>? = source.javaClass
        while (c != null && c != Any::class.java &&
            c != AnimeHttpSource::class.java && c != ParsedAnimeHttpSource::class.java &&
            c != eu.kanade.tachiyomi.source.online.HttpSource::class.java && c != eu.kanade.tachiyomi.source.online.ParsedHttpSource::class.java
        ) {
            if (c.declaredMethods.any { it.name == name }) return true
            c = c.superclass
        }
        return false
    }

    private fun toBridgeError(t: Throwable): BridgeError {
        if (t is BridgeError) return t
        var c: Throwable? = t
        var depth = 0
        while (c != null && depth++ < 12) {
            when (c) {
                is BridgeError -> return c
                is CloudflareBypassException -> return BridgeError(502, "cloudflare", c.message ?: "Cloudflare bot check")
                is HttpException -> return BridgeError(
                    if (c.code == 404) 404 else 502,
                    if (c.code == 404) "notfound" else "network",
                    "The site answered HTTP ${c.code}",
                )
                is io.ktor.client.plugins.ResponseException -> return BridgeError(
                    if (c.response.status.value == 404) 404 else 502,
                    if (c.response.status.value == 404) "notfound" else "network",
                    "The site answered HTTP ${c.response.status.value}",
                )
                is UnknownHostException -> return BridgeError(502, "network", "Cannot reach ${c.message}")
                is SocketTimeoutException -> return BridgeError(502, "network", "The site timed out")
                is SSLException -> return BridgeError(502, "network", "TLS error: ${c.message}")
                is IOException -> if (c.cause == null || c.cause === c) {
                    return BridgeError(502, "network", c.message ?: c.javaClass.simpleName)
                }
                is SerializationException, is org.json.JSONException ->
                    return BridgeError(500, "parse", "Could not parse the site's response: ${c.message}")
                is LinkageError -> return BridgeError(500, "internal", describeLoadError(c))
                is UnsupportedOperationException -> return BridgeError(501, "internal", c.message?.takeIf { it.isNotBlank() } ?: "Not supported by this source")
            }
            c = if (c.cause === c) null else c.cause
        }
        val root = rootCause(t)
        return when (root) {
            is NullPointerException, is IndexOutOfBoundsException, is NumberFormatException,
            is IllegalStateException, is NoSuchElementException, is ClassCastException,
            -> BridgeError(500, "parse", "The source could not read the site (${root.javaClass.simpleName}: ${root.message})")
            else -> BridgeError(500, "internal", "${root.javaClass.simpleName}: ${root.message}")
        }
    }
}
