package app.ink.ink

import android.content.Context
import com.chaquo.python.Python
import com.chaquo.python.android.AndroidPlatform
import java.util.concurrent.ConcurrentHashMap

/**
 * Runs yt-dlp's own Python release inside the app (Android can't start downloaded programs).
 * The Python side is src/main/python/ink_ytdlp.py.
 */
object YtDlp {
    /** What one run writes to; Python calls these. */
    class Sink(private val id: Int) {
        @Volatile
        private var stopped = false
        fun stop() { stopped = true }
        fun killed(): Boolean = stopped
        fun out(line: String) = InkNative.send("ytLine", mapOf("id" to id, "line" to line))
        fun err(text: String) = InkNative.send("ytErr", mapOf("id" to id, "text" to text))
    }

    private val running = ConcurrentHashMap<Int, Sink>()

    fun run(context: Context, id: Int, exe: String, args: List<String>): Int {
        val sink = Sink(id)
        running[id] = sink
        try {
            synchronized(this) {
                if (!Python.isStarted()) Python.start(AndroidPlatform(context.applicationContext))
            }
            return Python.getInstance().getModule("ink_ytdlp").callAttr("run", exe, args.toTypedArray(), sink).toInt()
        } finally {
            running.remove(id)
        }
    }

    fun kill(id: Int) {
        running[id]?.stop()
    }
}
