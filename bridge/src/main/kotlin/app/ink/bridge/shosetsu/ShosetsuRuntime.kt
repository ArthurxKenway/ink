package app.ink.bridge.shosetsu

import app.ink.bridge.BridgeError
import eu.kanade.tachiyomi.network.HttpException
import eu.kanade.tachiyomi.network.NetworkHelper
import okhttp3.CacheControl
import okhttp3.FormBody
import okhttp3.Headers
import okhttp3.MediaType
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import org.jsoup.Jsoup
import org.jsoup.nodes.Element
import org.luaj.vm2.Globals
import org.luaj.vm2.LoadState
import org.luaj.vm2.LuaError
import org.luaj.vm2.LuaTable
import org.luaj.vm2.LuaValue
import org.luaj.vm2.Varargs
import org.luaj.vm2.compiler.LuaC
import org.luaj.vm2.lib.Bit32Lib
import org.luaj.vm2.lib.CoroutineLib
import org.luaj.vm2.lib.PackageLib
import org.luaj.vm2.lib.StringLib
import org.luaj.vm2.lib.TableLib
import org.luaj.vm2.lib.VarArgFunction
import org.luaj.vm2.lib.jse.CoerceJavaToLua
import org.luaj.vm2.lib.jse.JseBaseLib
import org.luaj.vm2.lib.jse.JseMathLib
import org.luaj.vm2.lib.jse.JseOsLib
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.get
import java.net.URLEncoder
import java.nio.charset.StandardCharsets

/**
 * One Lua state for one Shosetsu extension, with the functions Shosetsu's extension
 * API gives scripts: requests (GET, POST, Request, the builders), HTML parsing
 * through jsoup (Document, GETDocument), Require for the repository's shared
 * libraries, and the Lua-side model and helpers from prelude.lua.
 *
 * A Lua state is not thread-safe; callers hold [lock] around every use.
 */
class ShosetsuRuntime(
    private val label: String,
    /** Source of a repository library's code, by name (lib/<name>.lua). */
    private val library: (String) -> String,
) {
    val lock = Any()
    val globals: Globals = Globals()
    private val libs = HashMap<String, LuaValue>()
    private val missingLibs = HashSet<String>()

    init {
        with(globals) {
            load(JseBaseLib())
            load(PackageLib())
            load(Bit32Lib())
            load(TableLib())
            load(StringLib())
            load(CoroutineLib())
            load(JseMathLib())
            load(JseOsLib())
        }
        LoadState.install(globals)
        LuaC.install(globals)
        // Extensions only need the network and their own repository; no files or processes.
        globals.set("dofile", LuaValue.NIL)
        globals.set("loadfile", LuaValue.NIL)
        val os = globals.get("os")
        for (k in listOf("execute", "exit", "remove", "rename", "tmpname", "getenv", "setlocale")) os.set(k, LuaValue.NIL)
        globals.get("package").set("loadlib", LuaValue.NIL)

        val requireFn = fn { a -> require(a.checkjstring(1)) }
        globals.set("Require", requireFn)
        globals.set("require", requireFn)

        globals.set("_ink_toTable", fn { a -> toTable(a.arg1()) })
        globals.set("_ink_urlEncode", fn { a -> LuaValue.valueOf(URLEncoder.encode(a.checkjstring(1), StandardCharsets.UTF_8)) })
        globals.set("_ink_log", fn { a -> System.err.println("[shosetsu:$label] ${a.optjstring(1, "")}"); LuaValue.NIL })

        // --- requests
        globals.set("DEFAULT_HEADERS", fn { coerce(Headers.Builder().build()) })
        globals.set("DEFAULT_CACHE_CONTROL", fn { coerce(CacheControl.Builder().build()) })
        globals.set("DEFAULT_BODY", fn { coerce(FormBody.Builder().build()) })
        globals.set("HeadersBuilder", fn { coerce(Headers.Builder()) })
        globals.set("FormBodyBuilder", fn { coerce(FormBody.Builder()) })
        globals.set("MediaType", fn { a -> coerce(a.checkjstring(1).toMediaType()) })
        globals.set("RequestBody", fn { a -> coerce(requestBody(a.arg1(), a.arg(2))) })
        globals.set("GET", fn { a -> coerce(get(a.checkjstring(1), a.arg(2), a.arg(3))) })
        globals.set("POST", fn { a -> coerce(post(a.checkjstring(1), a.arg(2), a.arg(3), a.arg(4))) })
        globals.set("Request", fn { a -> coerce(execute(request(a.arg1()))) })

        // --- HTML
        globals.set("Document", fn { a -> coerce(Jsoup.parse(a.checkjstring(1))) })
        globals.set("GETDocument", fn { a -> document(get(a.checkjstring(1), a.arg(2), a.arg(3))) })
        globals.set("POSTDocument", fn { a -> document(post(a.checkjstring(1), a.arg(2), a.arg(3), a.arg(4))) })
        globals.set("RequestDocument", fn { a -> document(request(a.arg1())) })
        globals.set("pageOfElem", fn { a -> LuaValue.valueOf(pageOfElem(a.arg1(), a.optboolean(2, false))) })

        val prelude = ShosetsuRuntime::class.java.getResourceAsStream("/shosetsu/prelude.lua")
            ?.use { it.readBytes().toString(StandardCharsets.UTF_8) }
            ?: error("prelude.lua is missing from the bridge jar")
        globals.load(prelude, "=prelude").call()
    }

    /** Runs an extension script and returns what it returns (its extension table). */
    fun run(code: String, chunk: String): LuaValue = globals.load(code, "@$chunk").call()

    private fun require(name: String): LuaValue {
        libs[name]?.let { return it }
        if (name in missingLibs) throw LuaError("library $name is not available")
        val code = try {
            library(name)
        } catch (e: Exception) {
            missingLibs += name
            throw LuaError("library $name is not available: ${e.message}")
        }
        val result = globals.load(code, "@lib/$name.lua").call()
        val value = if (result.isnil()) LuaValue.TRUE else result
        libs[name] = value
        return value
    }

    // ------------------------------------------------------------ requests

    private val client get() = Injekt.get<NetworkHelper>().client

    private fun headers(v: LuaValue): Headers? = when {
        v.isnil() -> null
        v.isuserdata() -> when (val o = v.touserdata()) {
            is Headers -> o
            is Headers.Builder -> o.build()
            else -> null
        }
        v.istable() -> Headers.Builder().apply {
            var k = LuaValue.NIL
            while (true) {
                val n = v.next(k)
                k = n.arg1()
                if (k.isnil()) break
                add(k.tojstring(), n.arg(2).tojstring())
            }
        }.build()
        else -> null
    }

    private fun cache(v: LuaValue): CacheControl? = (if (v.isuserdata()) v.touserdata() else null) as? CacheControl

    private fun requestBody(data: LuaValue, type: LuaValue): RequestBody {
        val media: MediaType? = when {
            type.isuserdata() -> type.touserdata() as? MediaType
            type.isstring() -> type.tojstring().toMediaType()
            else -> null
        }
        return data.optjstring("").toRequestBody(media ?: "application/x-www-form-urlencoded".toMediaType())
    }

    private fun body(v: LuaValue): RequestBody = when {
        v.isnil() -> FormBody.Builder().build()
        v.isuserdata() -> when (val o = v.touserdata()) {
            is RequestBody -> o
            is FormBody.Builder -> o.build()
            else -> throw LuaError("POST body must be a RequestBody, not ${o?.javaClass?.simpleName}")
        }
        v.isstring() -> requestBody(v, LuaValue.NIL)
        else -> throw LuaError("POST body must be a RequestBody")
    }

    private fun builder(url: String, h: LuaValue, c: LuaValue): Request.Builder {
        val b = try {
            Request.Builder().url(url)
        } catch (e: IllegalArgumentException) {
            throw LuaError("bad URL: $url")
        }
        headers(h)?.let { b.headers(it) }
        cache(c)?.let { b.cacheControl(it) }
        return b
    }

    private fun get(url: String, headers: LuaValue, cache: LuaValue): Request = builder(url, headers, cache).get().build()

    private fun post(url: String, headers: LuaValue, data: LuaValue, cache: LuaValue): Request =
        builder(url, headers, cache).post(body(data)).build()

    private fun request(v: LuaValue): Request = (if (v.isuserdata()) v.touserdata() else null) as? Request
        ?: throw LuaError("expected a request made with GET or POST")

    private fun execute(r: Request): Response = client.newCall(r).execute()

    private fun document(r: Request): LuaValue = execute(r).use { res ->
        if (!res.isSuccessful) throw HttpException(res.code)
        coerce(Jsoup.parse(res.body.string(), res.request.url.toString()))
    }

    private fun pageOfElem(v: LuaValue, keepScripts: Boolean): String {
        val el = (if (v.isuserdata()) v.touserdata() else null) as? Element ?: return v.optjstring("")
        val copy = el.clone()
        if (!keepScripts) copy.select("script, noscript").remove()
        return copy.outerHtml()
    }

    companion object {
        fun fn(f: (Varargs) -> LuaValue): LuaValue = object : VarArgFunction() {
            override fun invoke(args: Varargs): Varargs = f(args)
        }

        fun coerce(o: Any?): LuaValue = CoerceJavaToLua.coerce(o)

        /** A Lua table of a Lua table (itself), a Java collection or array, or nothing. */
        fun toTable(v: LuaValue): LuaTable {
            if (v is LuaTable) return v
            val out = LuaTable()
            if (!v.isuserdata()) return out
            val items: Iterable<Any?> = when (val o = v.touserdata()) {
                is Iterable<*> -> o
                is Array<*> -> o.asIterable()
                is Map<*, *> -> o.values
                else -> return out
            }
            var i = 1
            for (item in items) out.set(i++, coerce(item))
            return out
        }

        /** Items of a Lua list or a Java collection. */
        fun items(v: LuaValue): List<LuaValue> {
            val t = toTable(v)
            return (1..t.length()).map { t.get(it) }
        }

        fun str(v: LuaValue): String? = when {
            v.isnil() -> null
            v.isuserdata() -> v.touserdata()?.toString()
            else -> v.tojstring()
        }?.takeIf { it.isNotBlank() }

        fun strings(v: LuaValue): List<String> = when {
            v.isnil() -> emptyList()
            v.isstring() -> v.tojstring().split(',').map { it.trim() }.filter { it.isNotEmpty() }
            else -> items(v).mapNotNull { str(it)?.trim() }
        }
    }
}

/** Turns a Lua failure into the error the API reports, keeping a network cause visible. */
fun luaFailure(name: String, e: LuaError): Throwable {
    var c: Throwable? = e.cause
    while (c != null) {
        if (c is BridgeError || c is java.io.IOException || c is HttpException) return c
        c = if (c.cause === c) null else c.cause
    }
    val msg = (e.message ?: "").lineSequence().first().take(400)
    return BridgeError(500, "parse", "$name: $msg")
}
