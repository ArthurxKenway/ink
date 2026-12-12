package app.cash.quickjs

import org.mozilla.javascript.ConsString
import org.mozilla.javascript.Context
import org.mozilla.javascript.NativeArray
import org.mozilla.javascript.NativeObject
import org.mozilla.javascript.Scriptable
import org.mozilla.javascript.ScriptableObject
import org.mozilla.javascript.Undefined
import java.io.Closeable

/**
 * Stand-in for app.cash.quickjs.QuickJs (an Android-only native library), backed by
 * Mozilla Rhino. Covers the part extensions use: create(), evaluate(), close().
 * Results are converted to what QuickJS-Android returns: String, Boolean, Integer
 * or Double, Object[] for arrays, null for undefined.
 */
class QuickJs private constructor() : Closeable {
    private val cx: Context = Context.enter().apply {
        setInterpretedMode(true)
        setLanguageVersion(Context.VERSION_ES6)
    }
    private val scope: ScriptableObject = cx.initStandardObjects()
    private var closed = false

    fun evaluate(script: String): Any? = evaluate(script, "?")

    fun evaluate(script: String, fileName: String): Any? {
        check(!closed) { "QuickJs is closed" }
        val result = try {
            cx.evaluateString(scope, script, fileName, 1, null)
        } catch (e: org.mozilla.javascript.RhinoException) {
            throw QuickJsException(e.message ?: "JavaScript error", e)
        }
        return convert(result)
    }

    fun compile(sourceCode: String, fileName: String): ByteArray =
        throw UnsupportedOperationException("QuickJs.compile is not supported by ink-bridge")

    fun execute(bytecode: ByteArray): Any? =
        throw UnsupportedOperationException("QuickJs.execute is not supported by ink-bridge")

    fun set(name: String, type: Class<*>, value: Any) {
        ScriptableObject.putProperty(scope, name, Context.javaToJS(value, scope))
    }

    override fun close() {
        if (!closed) {
            closed = true
            Context.exit()
        }
    }

    private fun convert(value: Any?): Any? = when (value) {
        null, is Undefined -> null
        is ConsString -> value.toString()
        is CharSequence -> value.toString()
        is Boolean -> value
        is Number -> {
            val d = value.toDouble()
            if (d == Math.floor(d) && !d.isInfinite() && d >= Int.MIN_VALUE && d <= Int.MAX_VALUE) d.toInt() else d
        }
        is NativeArray -> Array(value.length.toInt()) { i -> convert(value.get(i, value)) }
        is NativeObject -> value.entries.associate { (k, v) -> k.toString() to convert(v) }
        is Scriptable -> Context.toString(value)
        else -> value
    }

    companion object {
        @JvmStatic
        fun create(): QuickJs = QuickJs()
    }
}

class QuickJsException(message: String, cause: Throwable? = null) : RuntimeException(message, cause)
