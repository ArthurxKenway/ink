package app.ink.bridge

import ireader.core.source.CatalogSource
import ireader.core.source.HttpSource
import ireader.core.source.model.ChapterInfo
import ireader.core.source.model.Filter
import ireader.core.source.model.ImageBase64
import ireader.core.source.model.ImageUrl
import ireader.core.source.model.MangaInfo
import ireader.core.source.model.MangasPageInfo
import ireader.core.source.model.MovieUrl
import ireader.core.source.model.Page
import ireader.core.source.model.PageComplete
import ireader.core.source.model.PageUrl
import ireader.core.source.model.Subtitle
import ireader.core.source.model.Text
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.floatOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import ireader.core.source.Source as NovelSource

// IReader's types, written in the same JSON shapes the bridge uses for Aniyomi and Mihon
// (SAnime, SEpisode, AnimeFilter), so Ink reads all three the same way.

private fun JsonElement?.nstr(): String? = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.contentOrNull

fun NovelSource.toSourceJson(): JsonObject = buildJsonObject {
    put("id", id.toString())
    put("name", name)
    put("lang", lang)
    put("baseUrl", (this@toSourceJson as? HttpSource)?.let { runCatching { it.baseUrl }.getOrNull() })
    put("supportsLatest", (this@toSourceJson as? CatalogSource)?.let { runCatching { it.getListings().size > 1 }.getOrNull() } ?: false)
    put("configurable", false)
    put("kind", "novel")
}

fun MangaInfo.toJson(): JsonObject = buildJsonObject {
    put("url", key)
    put("title", title)
    put("author", author.ifBlank { null })
    put("artist", artist.ifBlank { null })
    put("description", description.ifBlank { null })
    put("genre", genres.filter { it.isNotBlank() }.joinToString(", ").ifBlank { null })
    put("status", status.toInt())
    put("thumbnail_url", cover.ifBlank { null })
}

fun MangasPageInfo.toJson(): JsonObject = buildJsonObject {
    put("animes", JsonArray(mangas.map { it.toJson() }))
    put("hasNextPage", hasNextPage)
}

fun JsonObject.toMangaInfo(): MangaInfo = MangaInfo(
    key = this["url"].nstr() ?: "",
    title = this["title"].nstr() ?: "",
    artist = this["artist"].nstr() ?: "",
    author = this["author"].nstr() ?: "",
    description = this["description"].nstr() ?: "",
    genres = this["genre"].nstr()?.split(',')?.map { it.trim() }?.filter { it.isNotEmpty() } ?: emptyList(),
    status = (this["status"] as? JsonPrimitive)?.longOrNull ?: MangaInfo.UNKNOWN,
    cover = this["thumbnail_url"].nstr() ?: "",
)

fun ChapterInfo.toJson(): JsonObject = buildJsonObject {
    put("url", key)
    put("name", name)
    put("date_upload", dateUpload)
    put("chapter_number", number)
    put("scanlator", scanlator.ifBlank { null })
    put("type", type)
}

fun JsonObject.toChapterInfo(): ChapterInfo = ChapterInfo(
    key = this["url"].nstr() ?: "",
    name = this["name"].nstr() ?: "",
    dateUpload = (this["date_upload"] as? JsonPrimitive)?.longOrNull ?: 0L,
    number = (this["chapter_number"] as? JsonPrimitive)?.floatOrNull ?: -1f,
    scanlator = this["scanlator"].nstr() ?: "",
    type = (this["type"] as? JsonPrimitive)?.longOrNull ?: ChapterInfo.NOVEL,
)

// ---------------------------------------------------------------- chapter text

private fun escapeHtml(s: String) = buildString(s.length) {
    for (c in s) {
        when (c) {
            '<' -> append("&lt;")
            '>' -> append("&gt;")
            '&' -> append("&amp;")
            '"' -> append("&quot;")
            else -> append(c)
        }
    }
}

/** A chapter's pages as HTML for Ink's novel reader: one paragraph per text page. */
suspend fun chapterHtml(source: NovelSource, pages: List<Page>): String = buildString {
    for (p in pages) {
        val page: Page = if (p is PageUrl && source is HttpSource) source.getPage(p) else p
        when (page) {
            is Text -> page.text.split('\n').map { it.trim() }.filter { it.isNotEmpty() }.forEach {
                append("<p>").append(escapeHtml(it)).append("</p>\n")
            }
            is ImageUrl -> append("<p><img src=\"").append(escapeHtml(page.url)).append("\"></p>\n")
            is ImageBase64 -> {
                val data = if (page.data.startsWith("data:")) page.data else "data:image/jpeg;base64,${page.data}"
                append("<p><img src=\"").append(escapeHtml(data)).append("\"></p>\n")
            }
            is MovieUrl, is Subtitle, is PageUrl -> {}
            is PageComplete -> {}
        }
    }
}

// ---------------------------------------------------------------- filters

fun List<Filter<*>>.toNovelFiltersJson(): JsonArray = JsonArray(map { it.toJson() })

private fun strings(values: Array<String>): JsonArray = JsonArray(values.map { JsonPrimitive(it) })

private fun Filter<*>.toJson(): JsonObject = buildJsonObject {
    put("name", name)
    when (val f = this@toJson) {
        is Filter.Note -> put("type", "Header")
        is Filter.Text -> {
            put("type", "Text")
            put("state", f.value)
        }
        is Filter.Check -> if (f.allowsExclusion) {
            // Aniyomi's TriState: 0 ignore, 1 include, 2 exclude.
            put("type", "TriState")
            put("state", when (f.value) { true -> 1; false -> 2; null -> 0 })
        } else {
            put("type", "CheckBox")
            put("state", f.value == true)
        }
        is Filter.Select -> {
            put("type", "Select")
            put("values", strings(f.options))
            put("state", f.value)
        }
        is Filter.Group -> {
            put("type", "Group")
            put("state", JsonArray(f.filters.map { it.toJson() }))
        }
        is Filter.Sort -> {
            put("type", "Sort")
            put("values", strings(f.options))
            put(
                "state",
                f.value?.let {
                    buildJsonObject {
                        put("index", it.index)
                        put("ascending", it.ascending)
                    }
                } ?: JsonNull,
            )
        }
    }
}

fun List<Filter<*>>.applyNovelJson(json: JsonArray) {
    forEachIndexed { i, f -> (json.getOrNull(i) as? JsonObject)?.let { f.applyJson(it) } }
}

private fun Filter<*>.applyJson(j: JsonObject) {
    if (j["name"].nstr()?.let { it != name } == true) return
    val st = j["state"] ?: return
    when (val f = this) {
        is Filter.Text -> st.nstr()?.let { f.value = it }
        is Filter.Check -> {
            val p = st as? JsonPrimitive ?: return
            f.value = if (f.allowsExclusion) {
                when (p.intOrNull) { 1 -> true; 2 -> false; else -> null }
            } else {
                p.booleanOrNull ?: false
            }
        }
        is Filter.Select -> (st as? JsonPrimitive)?.intOrNull?.let { f.value = it }
        is Filter.Group -> {
            val arr = st as? JsonArray ?: return
            f.filters.forEachIndexed { i, c -> (arr.getOrNull(i) as? JsonObject)?.let { c.applyJson(it) } }
        }
        is Filter.Sort -> f.value = (st as? JsonObject)?.let {
            Filter.Sort.Selection((it["index"] as? JsonPrimitive)?.intOrNull ?: 0, (it["ascending"] as? JsonPrimitive)?.booleanOrNull ?: false)
        }
        is Filter.Note -> {}
    }
}

/** Puts the search words in the source's title filter (IReader searches through filters). */
fun List<Filter<*>>.setQuery(query: String): Boolean {
    for (f in this) {
        when (f) {
            is Filter.Title -> {
                f.value = query
                return true
            }
            is Filter.Group -> if (f.filters.setQuery(query)) return true
            else -> {}
        }
    }
    return false
}
