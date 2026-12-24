package app.ink.bridge.compat

import android.app.Application
import java.io.File

/** On Android the bridge's "Android layer" is Android itself. */
object AndroidHost {
    @Volatile
    private var app: Application? = null

    @Volatile
    private var data: File? = null

    fun init(application: Application, dataDir: File) {
        app = application
        data = dataDir
    }

    fun application(): Application = checkNotNull(app) { "ink-bridge has not been started" }

    fun dataDir(): File = checkNotNull(data) { "ink-bridge has not been started" }

    fun dir(name: String): File = File(dataDir(), name).apply { mkdirs() }
}
