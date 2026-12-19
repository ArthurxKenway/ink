package app.ink.bridge

import androidx.preference.EditTextPreference
import androidx.preference.ListPreference
import androidx.preference.MultiSelectListPreference
import androidx.preference.Preference
import androidx.preference.SwitchPreferenceCompat
import androidx.preference.TwoStatePreference
import eu.kanade.tachiyomi.animesource.AnimeCatalogueSource
import eu.kanade.tachiyomi.animesource.model.AnimeFilter
import eu.kanade.tachiyomi.animesource.model.AnimeFilterList
import eu.kanade.tachiyomi.animesource.model.AnimeUpdateStrategy
import eu.kanade.tachiyomi.animesource.model.AnimesPage
import eu.kanade.tachiyomi.animesource.model.FetchType
import eu.kanade.tachiyomi.animesource.model.SAnime
import eu.kanade.tachiyomi.animesource.model.SEpisode
import eu.kanade.tachiyomi.animesource.model.Track
import eu.kanade.tachiyomi.animesource.model.Video
import eu.kanade.tachiyomi.animesource.online.AnimeHttpSource
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.floatOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import okhttp3.Headers

// JSON shapes from docs/ANIYOMI_BRIDGE.md. Field names are Aniyomi's source-api names.

private fun JsonElement?.str(): String? = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.contentOrNull

private fun strings(values: Iterable<Any?>): JsonArray = JsonArray(values.map { JsonPrimitive(it?.toString()) })

/** Reads a lateinit property without throwing when the extension never set it. */
private inline fun <T> safe(block: () -> T): T? = try {
    block()
} catch (_: UninitializedPropertyAccessException) {
    null
}

// ---------------------------------------------------------------- extensions

fun LoadedExtension.toJson(): JsonObject = buildJsonObject {
    put("pkg", meta.pkg)
    put("name", meta.name)
    put("versionName", meta.versionName)
    put("versionCode", meta.versionCode)
    @Suppress("DEPRECATION")
    val langs = (sources.map { it.lang } + mangaSources.map { runCatching { it.lang }.getOrNull()?.takeIf { l -> l.isNotEmpty() } ?: it.language } + novelSources.map { it.lang }).distinct()
    put("lang", if (langs.size == 1) langs[0] else "all")
    put("nsfw", meta.nsfw)
    put("libVersion", meta.libVersion)
    put("kind", meta.kind)
    put("sources", JsonArray(sources.map { it.toSourceJson() } + mangaSources.map { it.toSourceJson() } + novelSources.map { it.toSourceJson() }))
    if (error != null) put("error", error)
}

fun AnimeCatalogueSource.toSourceJson(): JsonObject = buildJsonObject {
    put("id", id.toString())
    put("name", name)
    put("lang", lang)
    put("baseUrl", (this@toSourceJson as? AnimeHttpSource)?.let { runCatching { it.baseUrl }.getOrNull() })
    put("supportsLatest", supportsLatest)
    put("configurable", this@toSourceJson is eu.kanade.tachiyomi.animesource.ConfigurableAnimeSource)
}

// ---------------------------------------------------------------- anime

fun SAnime.toJson(): JsonObject = buildJsonObject {
    put("url", safe { url })
    put("title", safe { title } ?: "")
    put("artist", artist)
    put("author", author)
    put("description", description)
    put("genre", genre)
    put("status", status)
    put("thumbnail_url", thumbnail_url)
    put("background_url", safe { background_url })
    put("update_strategy", safe { update_strategy.name })
    put("fetch_type", safe { fetch_type.name })
    put("season_number", safe { season_number })
    put("initialized", initialized)
    safe { memo }?.takeIf { it.isNotEmpty() }?.let { put("memo", it) }
}

fun JsonObject.toSAnime(): SAnime = SAnime.create().also { a ->
    a.url = this["url"].str() ?: throw BridgeError(400, "internal", "SAnime.url is required")
    a.title = this["title"].str() ?: ""
    a.artist = this["artist"].str()
    a.author = this["author"].str()
    a.description = this["description"].str()
    a.genre = this["genre"].str()
    a.status = (this["status"] as? JsonPrimitive)?.intOrNull ?: 0
    a.thumbnail_url = this["thumbnail_url"].str()
    a.background_url = this["background_url"].str()
    a.initialized = (this["initialized"] as? JsonPrimitive)?.booleanOrNull ?: false
    this["update_strategy"].str()?.let { s -> AnimeUpdateStrategy.entries.firstOrNull { it.name == s } }?.let { a.update_strategy = it }
    this["fetch_type"].str()?.let { s -> FetchType.entries.firstOrNull { it.name == s } }?.let { a.fetch_type = it }
    (this["season_number"] as? JsonPrimitive)?.doubleOrNull?.let { a.season_number = it }
    (this["memo"] as? JsonObject)?.let { a.memo = it }
}

fun AnimesPage.toJson(): JsonObject = buildJsonObject {
    put("animes", JsonArray(animes.map { it.toJson() }))
    put("hasNextPage", hasNextPage)
}

// ---------------------------------------------------------------- episodes

fun SEpisode.toJson(): JsonObject = buildJsonObject {
    put("url", safe { url })
    put("name", safe { name } ?: "")
    put("date_upload", date_upload)
    put("episode_number", episode_number)
    put("scanlator", scanlator)
    put("fillermark", safe { fillermark } ?: false)
    put("summary", safe { summary })
    put("preview_url", safe { preview_url })
    safe { memo }?.takeIf { it.isNotEmpty() }?.let { put("memo", it) }
}

fun JsonObject.toSEpisode(): SEpisode = SEpisode.create().also { e ->
    e.url = this["url"].str() ?: throw BridgeError(400, "internal", "SEpisode.url is required")
    e.name = this["name"].str() ?: ""
    e.date_upload = (this["date_upload"] as? JsonPrimitive)?.longOrNull ?: 0L
    e.episode_number = (this["episode_number"] as? JsonPrimitive)?.floatOrNull ?: -1f
    e.scanlator = this["scanlator"].str()
    e.fillermark = (this["fillermark"] as? JsonPrimitive)?.booleanOrNull ?: false
    e.summary = this["summary"].str()
    e.preview_url = this["preview_url"].str()
    (this["memo"] as? JsonObject)?.let { e.memo = it }
}

// ---------------------------------------------------------------- videos

fun Video.toJson(sourceHeaders: Headers?, hoster: String?): JsonObject = buildJsonObject {
    put("url", url)
    put("quality", videoTitle)
    put("videoUrl", videoUrl)
    // Source headers first, the video's own headers win.
    val merged = LinkedHashMap<String, String>()
    sourceHeaders?.forEach { (k, v) -> merged[k] = v }
    headers?.forEach { (k, v) ->
        merged.keys.firstOrNull { it.equals(k, ignoreCase = true) }?.let { merged.remove(it) }
        merged[k] = v
    }
    put("headers", JsonObject(merged.mapValues { JsonPrimitive(it.value) }))
    put("subtitleTracks", tracks(subtitleTracks))
    put("audioTracks", tracks(audioTracks))
    resolution?.let { put("resolution", it) }
    bitrate?.let { put("bitrate", it) }
    if (preferred) put("preferred", true)
    if (hoster != null && hoster != eu.kanade.tachiyomi.animesource.model.Hoster.NO_HOSTER_LIST) put("hoster", hoster)
    if (timestamps.isNotEmpty()) {
        put(
            "timestamps",
            buildJsonArray {
                timestamps.forEach { t ->
                    add(
                        buildJsonObject {
                            put("start", t.start)
                            put("end", t.end)
                            put("name", t.name)
                            put("type", t.type.name)
                        },
                    )
                }
            },
        )
    }
}

private fun tracks(list: List<Track>): JsonArray = JsonArray(
    list.map { t ->
        buildJsonObject {
            put("url", t.url)
            put("lang", t.lang)
        }
    },
)

// ---------------------------------------------------------------- filters

fun AnimeFilterList.toJson(): JsonArray = JsonArray(map { it.toJson() })

fun AnimeFilter<*>.toJson(): JsonObject = buildJsonObject {
    put("name", name)
    when (val f = this@toJson) {
        is AnimeFilter.Header -> put("type", "Header")
        is AnimeFilter.Separator -> put("type", "Separator")
        is AnimeFilter.Select<*> -> {
            put("type", "Select")
            put("values", strings(f.values.asList()))
            put("state", f.state)
        }
        is AnimeFilter.Text -> {
            put("type", "Text")
            put("state", f.state)
        }
        is AnimeFilter.CheckBox -> {
            put("type", "CheckBox")
            put("state", f.state)
        }
        is AnimeFilter.TriState -> {
            put("type", "TriState")
            put("state", f.state)
        }
        is AnimeFilter.Group<*> -> {
            put("type", "Group")
            put("state", JsonArray(f.state.map { (it as? AnimeFilter<*>)?.toJson() ?: JsonPrimitive(it?.toString()) }))
        }
        is AnimeFilter.Sort -> {
            put("type", "Sort")
            put("values", strings(f.values.asList()))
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
fun AnimeFilterList.applyJson(json: JsonArray) {
    forEachIndexed { i, f -> (json.getOrNull(i) as? JsonObject)?.let { f.applyJson(it) } }
}

private fun AnimeFilter<*>.applyJson(j: JsonObject) {
    if (j["name"].str()?.let { it != name } == true) return
    val st = j["state"] ?: return
    when (val f = this) {
        is AnimeFilter.Select<*> -> (st as? JsonPrimitive)?.intOrNull?.let { f.state = it }
        is AnimeFilter.Text -> st.str()?.let { f.state = it }
        is AnimeFilter.CheckBox -> (st as? JsonPrimitive)?.booleanOrNull?.let { f.state = it }
        is AnimeFilter.TriState -> (st as? JsonPrimitive)?.intOrNull?.let { f.state = it }
        is AnimeFilter.Group<*> -> {
            val arr = st as? JsonArray ?: return
            f.state.forEachIndexed { i, child -> (child as? AnimeFilter<*>)?.let { c -> (arr.getOrNull(i) as? JsonObject)?.let { c.applyJson(it) } } }
        }
        is AnimeFilter.Sort -> {
            f.state = (st as? JsonObject)?.let {
                AnimeFilter.Sort.Selection(
                    (it["index"] as? JsonPrimitive)?.intOrNull ?: 0,
                    (it["ascending"] as? JsonPrimitive)?.booleanOrNull ?: false,
                )
            }
        }
        else -> {}
    }
}

// ---------------------------------------------------------------- preferences

fun Preference.toJson(): JsonObject = buildJsonObject {
    put("key", key)
    put("title", title?.toString())
    put("summary", runCatching { summary?.toString() }.getOrNull())
    put("enabled", isEnabled)
    put("visible", isVisible)
    when (val p = this@toJson) {
        is ListPreference -> {
            put("type", "list")
            put("entries", strings(p.entries?.asList() ?: emptyList()))
            put("entryValues", strings(p.entryValues?.asList() ?: emptyList()))
            put("value", p.value)
            put("default", p.defaultValue?.toString())
        }
        is MultiSelectListPreference -> {
            put("type", "multiSelect")
            put("entries", strings(p.entries?.asList() ?: emptyList()))
            put("entryValues", strings(p.entryValues?.asList() ?: emptyList()))
            put("value", strings(p.values))
            (p.defaultValue as? Set<*>)?.let { put("default", strings(it)) }
        }
        is TwoStatePreference -> {
            put("type", if (p is SwitchPreferenceCompat || p is androidx.preference.SwitchPreference) "switch" else "checkbox")
            put("value", p.isChecked)
            put("default", p.defaultValue as? Boolean)
        }
        is EditTextPreference -> {
            put("type", "editText")
            put("value", p.text)
            put("default", p.defaultValue?.toString())
            put("dialogTitle", p.dialogTitle?.toString())
            put("dialogMessage", p.dialogMessage?.toString())
        }
        else -> put("type", "info")
    }
}

/** Runs the extension's change listener like the Android settings UI would, then persists. */
fun Preference.applyJsonValue(value: JsonElement): Boolean {
    when (val p = this) {
        is ListPreference -> {
            val v = value.str() ?: throw BridgeError(400, "internal", "value must be a string")
            if (!p.callChangeListener(v)) return false
            p.value = v
        }
        is MultiSelectListPreference -> {
            val v: Set<String> = (value as? JsonArray)?.mapNotNull { it.str() }?.toCollection(LinkedHashSet())
                ?: throw BridgeError(400, "internal", "value must be an array of strings")
            if (!p.callChangeListener(v)) return false
            p.values = v
        }
        is TwoStatePreference -> {
            val v = (value as? JsonPrimitive)?.booleanOrNull ?: throw BridgeError(400, "internal", "value must be a boolean")
            if (!p.callChangeListener(v)) return false
            p.isChecked = v
        }
        is EditTextPreference -> {
            val v = value.str() ?: ""
            if (!p.callChangeListener(v)) return false
            p.text = v
        }
        else -> throw BridgeError(400, "internal", "${p.key} is not editable")
    }
    return true
}
