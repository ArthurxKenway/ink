package app.ink.bridge

import eu.kanade.tachiyomi.source.model.Filter
import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.MangasPage
import eu.kanade.tachiyomi.source.model.Page
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.model.UpdateStrategy
import eu.kanade.tachiyomi.source.online.HttpSource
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
import eu.kanade.tachiyomi.source.Source as MangaSource

// Mihon's manga types, written in the same JSON shapes as the anime ones (SAnime, SEpisode,
// AnimeFilter), so Ink reads both the same way. Chapters use the episode field names.

private fun JsonElement?.mstr(): String? = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.contentOrNull

private inline fun <T> msafe(block: () -> T): T? = try {
    block()
} catch (_: UninitializedPropertyAccessException) {
    null
} catch (_: IllegalStateException) {
    null
}

@Suppress("DEPRECATION")
fun MangaSource.toSourceJson(): JsonObject = buildJsonObject {
    put("id", id.toString())
    put("name", name)
    put("lang", runCatching { lang }.getOrNull()?.takeIf { it.isNotEmpty() } ?: language)
    put("baseUrl", (this@toSourceJson as? HttpSource)?.let { runCatching { it.baseUrl }.getOrNull() })
    put("supportsLatest", supportsLatest)
    put("configurable", this@toSourceJson is eu.kanade.tachiyomi.source.ConfigurableSource)
    put("kind", "manga")
}

fun SManga.toJson(): JsonObject = buildJsonObject {
    put("url", msafe { url })
    put("title", msafe { title } ?: "")
    put("artist", artist)
    put("author", author)
    put("description", description)
    put("genre", msafe { genre } ?: msafe { genres }?.joinToString(", "))
    put("status", status)
    put("thumbnail_url", thumbnail_url)
    put("background_url", msafe { banner })
    put("update_strategy", msafe { update_strategy.name })
    put("initialized", initialized)
    msafe { memo }?.takeIf { it.isNotEmpty() }?.let { put("memo", it) }
}

fun JsonObject.toSManga(): SManga = SManga.create().also { m ->
    m.url = this["url"].mstr() ?: throw BridgeError(400, "internal", "SManga.url is required")
    m.title = this["title"].mstr() ?: ""
    m.artist = this["artist"].mstr()
    m.author = this["author"].mstr()
    m.description = this["description"].mstr()
    m.genre = this["genre"].mstr()
    m.status = (this["status"] as? JsonPrimitive)?.intOrNull ?: 0
    m.thumbnail_url = this["thumbnail_url"].mstr()
    m.initialized = (this["initialized"] as? JsonPrimitive)?.booleanOrNull ?: false
    this["update_strategy"].mstr()?.let { s -> UpdateStrategy.entries.firstOrNull { it.name == s } }?.let { m.update_strategy = it }
    (this["memo"] as? JsonObject)?.let { m.memo = it }
}

/** "animes" on purpose: the same page shape as anime lists. */
fun MangasPage.toJson(): JsonObject = buildJsonObject {
    put("animes", JsonArray(mangas.map { it.toJson() }))
    put("hasNextPage", hasNextPage)
}

fun SChapter.toJson(): JsonObject = buildJsonObject {
    put("url", msafe { url })
    put("name", msafe { name } ?: "")
    put("date_upload", date_upload)
    put("episode_number", chapter_number)
    put("chapter_number", chapter_number)
    put("scanlator", scanlator)
    msafe { memo }?.takeIf { it.isNotEmpty() }?.let { put("memo", it) }
}

fun JsonObject.toSChapter(): SChapter = SChapter.create().also { c ->
    c.url = this["url"].mstr() ?: throw BridgeError(400, "internal", "SChapter.url is required")
    c.name = this["name"].mstr() ?: ""
    c.date_upload = (this["date_upload"] as? JsonPrimitive)?.longOrNull ?: 0L
    c.chapter_number = (this["chapter_number"] as? JsonPrimitive)?.floatOrNull
        ?: (this["episode_number"] as? JsonPrimitive)?.floatOrNull ?: -1f
    c.scanlator = this["scanlator"].mstr()
    (this["memo"] as? JsonObject)?.let { c.memo = it }
}

fun Page.toJson(i: Int): JsonObject = buildJsonObject {
    put("index", i)
    put("url", url)
    put("imageUrl", imageUrl)
}

fun JsonObject.toPage(): Page = Page(
    (this["index"] as? JsonPrimitive)?.intOrNull ?: 0,
    this["url"].mstr() ?: "",
    this["imageUrl"].mstr(),
    null as String?,
)

// ---------------------------------------------------------------- filters

fun FilterList.toJson(): JsonArray = JsonArray(map { it.toJson() })

private fun mstrings(values: Iterable<Any?>): JsonArray = JsonArray(values.map { JsonPrimitive(it?.toString()) })

fun Filter<*>.toJson(): JsonObject = buildJsonObject {
    put("name", name)
    when (val f = this@toJson) {
        is Filter.Header -> put("type", "Header")
        is Filter.Separator -> put("type", "Separator")
        is Filter.Select<*> -> {
            put("type", "Select")
            put("values", mstrings(f.values.asList()))
            put("state", f.state)
        }
        is Filter.Text -> {
            put("type", "Text")
            put("state", f.state)
        }
        is Filter.CheckBox -> {
            put("type", "CheckBox")
            put("state", f.state)
        }
        is Filter.TriState -> {
            put("type", "TriState")
            put("state", f.state)
        }
        is Filter.Group<*> -> {
            put("type", "Group")
            put("state", JsonArray(f.state.map { (it as? Filter<*>)?.toJson() ?: JsonPrimitive(it?.toString()) }))
        }
        is Filter.Sort -> {
            put("type", "Sort")
            put("values", mstrings(f.values.asList()))
            put(
                "state",
                f.state?.let {
                    buildJsonObject {
                        put("index", it.index)
                        put("ascending", it.ascending)
                    }
                } ?: JsonNull,
            )
        }
    }
}

/** Copies states from Ink's JSON onto the source's own filter list, matched by position. */
fun FilterList.applyJson(json: JsonArray) {
    forEachIndexed { i, f -> (json.getOrNull(i) as? JsonObject)?.let { f.applyJson(it) } }
}

private fun Filter<*>.applyJson(j: JsonObject) {
    if (j["name"].mstr()?.let { it != name } == true) return
    val st = j["state"] ?: return
    when (val f = this) {
        is Filter.Select<*> -> (st as? JsonPrimitive)?.intOrNull?.let { f.state = it }
        is Filter.Text -> st.mstr()?.let { f.state = it }
        is Filter.CheckBox -> (st as? JsonPrimitive)?.booleanOrNull?.let { f.state = it }
        is Filter.TriState -> (st as? JsonPrimitive)?.intOrNull?.let { f.state = it }
        is Filter.Group<*> -> {
            val arr = st as? JsonArray ?: return
            f.state.forEachIndexed { i, child -> (child as? Filter<*>)?.let { c -> (arr.getOrNull(i) as? JsonObject)?.let { c.applyJson(it) } } }
        }
        is Filter.Sort -> {
            f.state = (st as? JsonObject)?.let {
                Filter.Sort.Selection(
                    (it["index"] as? JsonPrimitive)?.intOrNull ?: 0,
                    (it["ascending"] as? JsonPrimitive)?.booleanOrNull ?: false,
                )
            }
        }
        else -> {}
    }
}
