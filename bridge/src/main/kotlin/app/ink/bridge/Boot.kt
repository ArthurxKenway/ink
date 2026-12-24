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

const val BRIDGE_VERSION = "0.1.0"

/** Highest Aniyomi extensions-lib version whose API this bridge provides. */
const val EXTENSIONS_LIB = "17"

/**
 * Sets up what extensions pull from Injekt, loads everything installed in [dataDir] and
 * starts answering on 127.0.0.1. [AndroidHost] must be ready. Returns the server and its address.
 */
fun bootBridge(dataDir: File, token: String, port: Int): Pair<BridgeServer, String> {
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

    val server = BridgeServer(extensions, ShosetsuManager(File(dataDir, "shosetsu")), token, port)
    return server to server.start()
}
