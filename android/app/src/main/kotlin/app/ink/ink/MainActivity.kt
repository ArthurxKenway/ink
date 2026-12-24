package app.ink.ink

import android.content.Context
import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache

/**
 * Ink's one window. The Flutter engine belongs to the app, not to this window, so music,
 * downloads and extensions carry on when Android closes the window to save memory.
 */
class MainActivity : FlutterActivity() {
    override fun provideFlutterEngine(context: Context): FlutterEngine {
        val cache = FlutterEngineCache.getInstance()
        return cache.get(ENGINE) ?: FlutterEngine(context.applicationContext).also { cache.put(ENGINE, it) }
    }

    override fun shouldDestroyEngineWithHost() = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        InkNative.attach(this, flutterEngine)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Only a fresh start: a rotated or restored window would open its old link again.
        if (savedInstanceState == null) InkNative.opened(this, intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        InkNative.opened(this, intent)
    }

    override fun onDestroy() {
        InkNative.detach(this)
        super.onDestroy()
    }

    /** Back on Home leaves Ink open behind, like the Home button, so nothing stops. */
    override fun popSystemNavigator(): Boolean {
        moveTaskToBack(true)
        return true
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!InkNative.activityResult(requestCode, resultCode, data)) super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (!InkNative.permissionResult(requestCode, grantResults)) {
            super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        }
    }

    companion object {
        private const val ENGINE = "ink"
    }
}
