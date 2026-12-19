package app.ink.bridge

import android.app.Application
import android.content.Context
import app.ink.bridge.compat.AndroidHost
import app.ink.bridge.shosetsu.ShosetsuManager
import eu.kanade.tachiyomi.network.JavaScriptEngine
import eu.kanade.tachiyomi.network.NetworkHelper
import kotlinx.serialization.json.Json
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.addSingleton
import java.io.File
import kotlin.system.exitProcess

const val BRIDGE_VERSION = "0.1.0"

/** Highest Aniyomi extensions-lib version whose API this bridge provides. */
const val EXTENSIONS_LIB = "17"

fun main(args: Array<String>) {
    var port = 0
    var data: File? = null
    var i = 0
    while (i < args.size) {
        when (args[i]) {
            "--port" -> port = args.getOrNull(++i)?.toIntOrNull() ?: usage("--port needs a number")
            "--data" -> data = File(args.getOrNull(++i) ?: usage("--data needs a directory"))
            "--version" -> {
                println("ink-bridge $BRIDGE_VERSION (extensions-lib $EXTENSIONS_LIB)")
                return
            }
            else -> usage("unknown argument ${args[i]}")
        }
        i++
    }
    val dataDir = (data ?: usage("--data is required")).absoluteFile
    dataDir.mkdirs()
    if (!dataDir.isDirectory) usage("cannot create $dataDir")

    val token = System.getenv("INK_BRIDGE_TOKEN")
    if (token.isNullOrEmpty()) {
        System.err.println("ink-bridge: INK_BRIDGE_TOKEN is not set; refusing to start without it")
        exitProcess(2)
    }

    // Android compatibility layer and the services extensions pull from Injekt.
    AndroidHost.init(dataDir)
    val app = AndroidHost.application()
    val json = Json {
        ignoreUnknownKeys = true
        explicitNulls = false
    }
    Injekt.addSingleton<Application>(app)
    Injekt.addSingleton<Context>(app)
    Injekt.addSingleton<Json>(json)
    Injekt.addSingleton<NetworkHelper>(NetworkHelper(app))
    Injekt.addSingleton<JavaScriptEngine>(JavaScriptEngine(app))

    val extensions = ExtensionManager(File(dataDir, "extensions"))
    extensions.loadInstalled()
    Addons.load(dataDir)

    val shosetsu = ShosetsuManager(File(dataDir, "shosetsu"))

    val server = BridgeServer(extensions, shosetsu, token, port)
    val url = server.start()

    // Ink waits for exactly this line on stdout.
    println("INK_BRIDGE_LISTENING $url")
    System.out.flush()

    Runtime.getRuntime().addShutdownHook(Thread { server.stop() })
    // Exit when Ink closes our stdin (it died or stopped us), so no orphan JVM is left behind.
    Thread({
        try {
            while (System.`in`.read() != -1) { /* ignore */ }
        } catch (_: Exception) {
        }
        if (System.getenv("INK_BRIDGE_IGNORE_STDIN") == null) {
            System.err.println("ink-bridge: stdin closed, exiting")
            exitProcess(0)
        }
    }, "stdin-watch").apply { isDaemon = true }.start()
}

private fun usage(message: String): Nothing {
    System.err.println("ink-bridge: $message")
    System.err.println("usage: java -jar ink-bridge.jar --port <port|0> --data <dir>")
    exitProcess(2)
}
