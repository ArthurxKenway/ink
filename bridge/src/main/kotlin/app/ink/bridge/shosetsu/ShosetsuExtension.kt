package app.ink.bridge.shosetsu

import app.ink.bridge.BridgeError
import app.ink.bridge.shosetsu.ShosetsuRuntime.Companion.items
import app.ink.bridge.shosetsu.ShosetsuRuntime.Companion.str
import app.ink.bridge.shosetsu.ShosetsuRuntime.Companion.strings
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.put
import org.luaj.vm2.LuaError
import org.luaj.vm2.LuaTable
import org.luaj.vm2.LuaValue
import java.net.URI

/** A loaded Shosetsu extension: its Lua table, and the calls Ink makes on it. */
class ShosetsuExtension(
    val meta: ShosetsuMeta,
    private val rt: ShosetsuRuntime,
    private val ext: LuaValue,
) {
    val scriptId: Int? = ext.get("id").takeIf { it.isnumber() }?.toint()
    val name: String = str(ext.get("name")) ?: meta.name
    val baseUrl: String? = str(ext.get("baseURL"))
    val imageUrl: String? = str(ext.get("imageURL"))
    private val listings: List<LuaValue> = items(ext.get("listings")).filter { it.istable() && it.get("fn").isfunction() }
    private val searchFn: LuaValue = ext.get("search")
    val hasSearch: Boolean = searchFn.isfunction() && ext.get("hasSearch").let { it.isnil() || it.toboolean() }
    private val searchIncrements: Boolean = ext.get("isSearchIncrementing").let { it.isnil() || it.toboolean() }
    private val startIndex: Int = ext.get("startIndex").let { if (it.isnumber()) it.toint() else 1 }
    private val chapterType: Int? = ext.get("chapterType").takeIf { it.isnumber() }?.toint()
    private val searchFilters: List<LuaValue> = items(ext.get("searchFilters"))
    private val queryKey: LuaValue = rt.globals.get("QUERY")
    private val pageKey: LuaValue = rt.globals.get("PAGE")

    /** Index of the "latest" listing: one named so, or else the second one. */
    private val latestIndex: Int? = listings.indexOfFirst { listingName(it).contains("latest", true) || listingName(it).contains("new", true) }
        .takeIf { it > 0 } ?: if (listings.size > 1) 1 else null

    init {
        if (listings.isEmpty() && !hasSearch) throw BridgeError(500, "parse", "$name has no listings and no search")
        if (!ext.get("parseNovel").isfunction()) throw BridgeError(500, "parse", "$name has no parseNovel function")
        if (!ext.get("getPassage").isfunction()) throw BridgeError(500, "parse", "$name has no getPassage function")
    }

    private fun listingName(l: LuaValue) = str(l.get("name")) ?: ""

    fun infoJson(): JsonObject = buildJsonObject {
        put("id", meta.id)
        put("name", name)
        put("lang", meta.lang)
        put("version", meta.version)
        put("iconUrl", meta.iconUrl ?: imageUrl)
        put("baseUrl", baseUrl)
        put("hasSearch", hasSearch)
        put("supportsLatest", latestIndex != null)
        put("listings", JsonArray(listings.map { JsonPrimitive(listingName(it)) }))
    }

    private fun <T> call(block: () -> T): T = synchronized(rt.lock) {
        try {
            block()
        } catch (e: LuaError) {
            throw luaFailure(name, e)
        } catch (e: StackOverflowError) {
            throw BridgeError(500, "parse", "$name recursed too deeply")
        }
    }

    // ------------------------------------------------------------ catalogue

    fun popular(page: Int): JsonObject = listing(0, page)

    fun latest(page: Int): JsonObject =
        listing(latestIndex ?: throw BridgeError(404, "notfound", "$name has no latest list"), page)

    private fun listing(index: Int, page: Int): JsonObject {
        val l = listings.getOrNull(index)
        if (l == null) {
            // An extension with search only browses by an empty search.
            if (hasSearch) return search("", page, null)
            throw BridgeError(404, "notfound", "$name has no listings")
        }
        val increments = l.get("increments").toboolean()
        if (!increments && page > 1) return novelsPage(emptyList(), false)
        val data = data("", page, null)
        val result = call { l.get("fn").call(data, LuaValue.valueOf(startIndex + page - 1)) }
        val novels = novels(result)
        return novelsPage(novels, increments && novels.isNotEmpty())
    }

    fun search(query: String, page: Int, filters: JsonArray?): JsonObject {
        if (!hasSearch) throw BridgeError(501, "internal", "$name has no search")
        if (!searchIncrements && page > 1) return novelsPage(emptyList(), false)
        val data = data(query, page, filters)
        val result = call { searchFn.call(data, LuaValue.valueOf(startIndex + page - 1)) }
        val novels = novels(result)
        return novelsPage(novels, searchIncrements && novels.isNotEmpty())
    }

    private fun data(query: String, page: Int, filters: JsonArray?): LuaTable {
        val t = LuaTable()
        defaults(searchFilters, t)
        if (filters != null) apply(searchFilters, filters, t)
        t.set(queryKey, LuaValue.valueOf(query))
        t.set(pageKey, LuaValue.valueOf(startIndex + page - 1))
        return t
    }

    private fun novelsPage(novels: List<JsonObject>, hasNext: Boolean) = buildJsonObject {
        put("novels", JsonArray(novels))
        put("hasNextPage", hasNext)
    }

    private fun novels(v: LuaValue): List<JsonObject> = items(v).mapNotNull { n ->
        val link = str(n.get("link")) ?: return@mapNotNull null
        buildJsonObject {
            put("link", link)
            put("title", str(n.get("title")) ?: "")
            put("imageURL", absolute(str(n.get("imageURL"))))
            put("webUrl", webUrl(link, NOVEL))
        }
    }

    // ------------------------------------------------------------ filters

    fun filtersJson(): JsonArray = JsonArray(searchFilters.map { filterJson(it) })

    private fun type(f: LuaValue) = str(f.get("type")) ?: ""

    private fun filterJson(f: LuaValue): JsonObject = buildJsonObject {
        put("name", str(f.get("name")) ?: "")
        when (type(f)) {
            "Text" -> { put("type", "Text"); put("state", "") }
            "Switch", "CheckBox" -> { put("type", "CheckBox"); put("state", false) }
            "TriState" -> { put("type", "TriState"); put("state", 0) }
            "Select" -> {
                put("type", "Select")
                put("values", JsonArray(strings(f.get("choices")).map { JsonPrimitive(it) }))
                put("state", 0)
            }
            "Group" -> {
                put("type", "Group")
                put("state", JsonArray(items(f.get("filters")).map { filterJson(it) }))
            }
            "Separator" -> put("type", "Separator")
            else -> put("type", "Header")
        }
    }

    private fun defaults(filters: List<LuaValue>, out: LuaTable) {
        for (f in filters) {
            val id = f.get("id")
            when (type(f)) {
                "Group" -> defaults(items(f.get("filters")), out)
                "Text" -> if (!id.isnil()) out.set(id, LuaValue.valueOf(""))
                "Switch", "CheckBox" -> if (!id.isnil()) out.set(id, LuaValue.FALSE)
                "TriState", "Select" -> if (!id.isnil()) out.set(id, LuaValue.valueOf(0))
            }
        }
    }

    /** Ink's filter states, matched by position, into the data table by filter id. */
    private fun apply(filters: List<LuaValue>, json: JsonArray, out: LuaTable) {
        filters.forEachIndexed { i, f ->
            val j = json.getOrNull(i) as? JsonObject ?: return@forEachIndexed
            val st = j["state"] ?: return@forEachIndexed
            val id = f.get("id")
            when (type(f)) {
                "Group" -> (st as? JsonArray)?.let { apply(items(f.get("filters")), it, out) }
                "Text" -> if (!id.isnil()) (st as? JsonPrimitive)?.contentOrNull?.let { out.set(id, LuaValue.valueOf(it)) }
                "Switch", "CheckBox" -> if (!id.isnil()) (st as? JsonPrimitive)?.booleanOrNull?.let { out.set(id, LuaValue.valueOf(it)) }
                "TriState", "Select" -> if (!id.isnil()) (st as? JsonPrimitive)?.intOrNull?.let { out.set(id, LuaValue.valueOf(it)) }
            }
        }
    }

    // ------------------------------------------------------------ novel and chapters

    fun details(link: String): JsonObject {
        val info = call { ext.get("parseNovel").call(LuaValue.valueOf(link), LuaValue.TRUE) }
        if (!info.istable()) throw BridgeError(500, "parse", "$name returned no novel information")
        val chapters = items(info.get("chapters")).mapIndexedNotNull { i, c ->
            val url = str(c.get("link")) ?: return@mapIndexedNotNull null
            val order = c.get("order").takeIf { it.isnumber() }?.todouble()
            Triple(i, order, buildJsonObject {
                put("link", url)
                put("title", str(c.get("title")) ?: "")
                put("release", str(c.get("release")))
                put("order", order)
                put("webUrl", webUrl(url, CHAPTER))
            })
        }
        // Reading order: by the extension's order where it gives one, else as listed.
        val sorted = if (chapters.isNotEmpty() && chapters.all { it.second != null }) {
            chapters.sortedWith(compareBy({ it.second }, { it.first }))
        } else {
            chapters
        }
        return buildJsonObject {
            put("link", link)
            put("title", str(info.get("title")) ?: "")
            put("imageURL", absolute(str(info.get("imageURL"))))
            put("description", str(info.get("description")))
            put("status", status(info.get("status")))
            put("genres", JsonArray((strings(info.get("genres")) + strings(info.get("tags"))).distinct().map { JsonPrimitive(it) }))
            put("authors", JsonArray(strings(info.get("authors")).map { JsonPrimitive(it) }))
            put("artists", JsonArray(strings(info.get("artists")).map { JsonPrimitive(it) }))
            put("alternativeTitles", JsonArray(strings(info.get("alternativeTitles")).map { JsonPrimitive(it) }))
            put("webUrl", webUrl(link, NOVEL))
            put("chapters", JsonArray(sorted.map { it.third }))
        }
    }

    /** Shosetsu's status, as the Aniyomi number Ink already reads. */
    private fun status(v: LuaValue): Int {
        if (v.isnumber()) return when (v.toint()) {
            0 -> 1
            1 -> 2
            2 -> 6
            else -> 0
        }
        val s = str(v)?.lowercase() ?: return 0
        return when {
            "complet" in s -> 2
            "pause" in s || "hiatus" in s -> 6
            "publish" in s || "ongoing" in s -> 1
            else -> 0
        }
    }

    /** A chapter's text as HTML for Ink's reader. */
    fun passage(link: String): String {
        val r = call { ext.get("getPassage").call(LuaValue.valueOf(link)) }
        val text = str(r) ?: throw BridgeError(500, "parse", "$name returned an empty chapter")
        return when (chapterType) {
            CT_HTML -> text
            CT_MARKDOWN -> markdownToHtml(text)
            CT_EPUB, CT_PDF -> throw BridgeError(501, "internal", "$name serves chapters as ${if (chapterType == CT_EPUB) "EPUB" else "PDF"}, which Ink does not read yet")
            else -> if (LOOKS_HTML.containsMatchIn(text)) text else textToHtml(text)
        }
    }

    // ------------------------------------------------------------ URLs

    private fun absolute(url: String?): String? {
        val base = baseUrl
        if (url == null || base == null || url.startsWith("http://") || url.startsWith("https://")) return url
        return runCatching { URI(base.trimEnd('/') + "/").resolve(url).toString() }.getOrDefault(url)
    }

    private fun webUrl(link: String, kind: Int): String? {
        val expand = ext.get("expandURL")
        if (expand.isfunction()) {
            val keyName = if (kind == NOVEL) "KEY_NOVEL_URL" else "KEY_CHAPTER_URL"
            val r = runCatching { synchronized(rt.lock) { expand.call(LuaValue.valueOf(link), rt.globals.get(keyName)) } }.getOrNull()
            str(r ?: LuaValue.NIL)?.let { return it }
        }
        return absolute(link)
    }

    companion object {
        private const val NOVEL = 1
        private const val CHAPTER = 2
        private const val CT_HTML = 1
        private const val CT_EPUB = 2
        private const val CT_PDF = 3
        private const val CT_MARKDOWN = 4
        private val LOOKS_HTML = Regex("<(p|br|div|span|img|h[1-6]|em|strong|i|b)(\\s[^>]*)?/?>", RegexOption.IGNORE_CASE)

        private fun esc(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")

        fun textToHtml(text: String): String =
            text.replace("\r\n", "\n").split('\n').map { it.trim() }.filter { it.isNotEmpty() }
                .joinToString("\n") { "<p>${esc(it)}</p>" }

        /** Enough Markdown for chapter text: paragraphs, headings, emphasis, rules. */
        fun markdownToHtml(md: String): String =
            md.replace("\r\n", "\n").split(Regex("\n\\s*\n")).map { it.trim() }.filter { it.isNotEmpty() }.joinToString("\n") { block ->
                val h = Regex("^(#{1,6})\\s+(.*)$").find(block)
                when {
                    h != null && '\n' !in block -> "<h${h.groupValues[1].length}>${inline(h.groupValues[2])}</h${h.groupValues[1].length}>"
                    block.matches(Regex("^([-*_]\\s*){3,}$")) -> "<hr>"
                    else -> "<p>${block.split('\n').joinToString("<br>") { inline(it.trim()) }}</p>"
                }
            }

        private fun inline(s: String): String = esc(s)
            .replace(Regex("\\*\\*(.+?)\\*\\*"), "<strong>$1</strong>")
            .replace(Regex("(?<![*\\w])\\*(?!\\s)(.+?)(?<!\\s)\\*(?![*\\w])"), "<em>$1</em>")
            .replace(Regex("(?<!\\w)_(?!\\s)(.+?)(?<!\\s)_(?!\\w)"), "<em>$1</em>")
    }
}
