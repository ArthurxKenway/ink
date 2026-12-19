package app.ink.bridge

import eu.kanade.tachiyomi.network.NetworkHelper
import io.ktor.client.HttpClient
import io.ktor.client.engine.okhttp.OkHttp
import io.ktor.client.plugins.BrowserUserAgent
import io.ktor.client.plugins.contentnegotiation.ContentNegotiation
import io.ktor.serialization.gson.gson
import ireader.core.http.BrowserEngine
import ireader.core.http.CookieSynchronizer
import ireader.core.http.HttpClientsInterface
import ireader.core.http.NetworkConfig
import ireader.core.http.SSLConfiguration
import ireader.core.prefs.Preference
import ireader.core.prefs.PreferenceStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.serialization.KSerializer
import kotlinx.serialization.builtins.SetSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.modules.SerializersModule
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.get
import java.io.File

/**
 * What IReader extensions get from the app (ireader.core.source.Dependencies): Ktor clients
 * on the bridge's own OkHttp client, so they share its cookies, Private DNS and split TLS.
 * Nothing here works around bot checks: the bypass handler stays IReader's no-op one.
 */
object IReaderRuntime {
    val httpClients: HttpClientsInterface by lazy { InkHttpClients() }

    fun preferences(dir: File): PreferenceStore = JsonPreferenceStore(File(dir, "preferences.json"))
}

private class InkHttpClients : HttpClientsInterface {
    override val browser = BrowserEngine()
    override val config = NetworkConfig()
    override val sslConfig = SSLConfiguration()
    override val cookieSynchronizer = CookieSynchronizer()

    private fun client() = HttpClient(OkHttp) {
        BrowserUserAgent()
        engine { preconfigured = Injekt.get<NetworkHelper>().client }
        install(ContentNegotiation) { gson() }
    }

    override val default: HttpClient by lazy { client() }

    /** IReader routes Cloudflare-protected sites here; for Ink it is the same plain client. */
    override val cloudflareClient: HttpClient get() = default
}

/** One extension's settings, kept as strings in a JSON file in its folder. */
private class JsonPreferenceStore(private val file: File) : PreferenceStore {
    private val values: MutableStateFlow<Map<String, String>> = MutableStateFlow(load())

    private fun load(): Map<String, String> = try {
        if (!file.isFile) {
            emptyMap()
        } else {
            Json.parseToJsonElement(file.readText()).jsonObject.mapValues { (it.value as? JsonPrimitive)?.contentOrNull ?: it.value.toString() }
        }
    } catch (e: Exception) {
        System.err.println("[ink-bridge] could not read $file: $e")
        emptyMap()
    }

    @Synchronized
    private fun write(change: (MutableMap<String, String>) -> Unit) {
        val next = values.value.toMutableMap().also(change)
        values.value = next
        runCatching {
            file.parentFile?.mkdirs()
            file.writeText(JsonObject(next.mapValues { JsonPrimitive(it.value) }).toString())
        }.onFailure { System.err.println("[ink-bridge] could not save $file: $it") }
    }

    private inner class Pref<T>(
        private val key: String,
        private val default: T,
        private val encode: (T) -> String,
        private val decode: (String) -> T,
    ) : Preference<T> {
        private fun read(m: Map<String, String>): T = m[key]?.let { runCatching { decode(it) }.getOrNull() } ?: default
        override fun key() = key
        override fun get(): T = read(values.value)
        override fun set(value: T) = write { it[key] = encode(value) }
        override fun isSet() = values.value.containsKey(key)
        override fun delete() = write { it.remove(key) }
        override fun defaultValue() = default
        override fun changes(): Flow<T> = values.map { read(it) }
        override fun stateIn(scope: CoroutineScope): StateFlow<T> = changes().stateIn(scope, SharingStarted.Eagerly, get())
    }

    override fun getString(key: String, defaultValue: String): Preference<String> = Pref(key, defaultValue, { it }, { it })
    override fun getLong(key: String, defaultValue: Long): Preference<Long> = Pref(key, defaultValue, { it.toString() }, { it.toLong() })
    override fun getInt(key: String, defaultValue: Int): Preference<Int> = Pref(key, defaultValue, { it.toString() }, { it.toInt() })
    override fun getFloat(key: String, defaultValue: Float): Preference<Float> = Pref(key, defaultValue, { it.toString() }, { it.toFloat() })
    override fun getBoolean(key: String, defaultValue: Boolean): Preference<Boolean> = Pref(key, defaultValue, { it.toString() }, { it.toBooleanStrict() })

    override fun getStringSet(key: String, defaultValue: Set<String>): Preference<Set<String>> = Pref(
        key,
        defaultValue,
        { Json.encodeToString(SetSerializer(String.serializer()), it) },
        { Json.decodeFromString(SetSerializer(String.serializer()), it) },
    )

    override fun <T> getObject(key: String, defaultValue: T, serializer: (T) -> String, deserializer: (String) -> T): Preference<T> =
        Pref(key, defaultValue, serializer, deserializer)

    override fun <T> getJsonObject(key: String, defaultValue: T, serializer: KSerializer<T>, serializersModule: SerializersModule): Preference<T> {
        val json = Json { this.serializersModule = serializersModule; ignoreUnknownKeys = true }
        return Pref(key, defaultValue, { json.encodeToString(serializer, it) }, { json.decodeFromString(serializer, it) })
    }
}
