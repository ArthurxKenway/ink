package app.ink.ink

import android.Manifest
import android.app.Application
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import app.ink.pc.PcEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest

/** Windows games on Android: what lib/games/pc/pc_engine.dart asks for. The engine itself is the pcgames module. */
object PcGames {
    fun mayReadFiles(c: Context): Boolean =
        if (Build.VERSION.SDK_INT >= 30) Environment.isExternalStorageManager()
        else c.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED

    fun handle(app: Application, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pcStatus" -> InkNative.background(result) {
                val no = PcEngine.unsupported(app)
                mapOf(
                    "unsupported" to no,
                    "installed" to (no == null && PcEngine.installed(app)),
                    "files" to mayReadFiles(app),
                    "games" to PcEngine.gamesDir(app).path,
                    "folder" to PcEngine.dir(app).path,
                    "storage" to storage(app),
                    "device" to if (no == null) PcEngine.device(app).toString() else "{}",
                )
            }
            "pcInstall" -> InkNative.background(result) {
                val apk = File(call.argument<String>("file")!!)
                if (sha256(apk) != call.argument<String>("sha256")) {
                    apk.delete()
                    error("The download arrived damaged. Try again.")
                }
                PcEngine.install(app, apk) { InkNative.send("pcProgress", it) }
                apk.delete()
                null
            }
            "pcRemove" -> InkNative.background(result) { PcEngine.remove(app) }
            "pcDrives" -> InkNative.background(result) { PcEngine.drives(app) }
            "pcForget" -> InkNative.background(result) { PcEngine.forget(app, call.arguments as String) }
            "pcPlay" -> InkNative.background(result) {
                val game = JSONObject(call.arguments as String)
                // The one that's open only has to come back to the front.
                val intent = if (PcEngine.running(app) == game.getString("id")) PcEngine.reopen(app) else PcEngine.prepare(app, game)
                InkNative.start(intent)
            }
            "pcStop" -> InkNative.background(result) { PcEngine.stop(app) }
            // What's open now, and how the last one ended when nothing is.
            "pcLast" -> InkNative.background(result) {
                val running = PcEngine.running(app)
                mapOf("running" to running, "last" to if (running == null) PcEngine.takeLast(app) else null)
            }
            else -> result.notImplemented()
        }
    }

    /** The shared storage and any memory cards, by name. */
    private fun storage(c: Context): Map<String, String> {
        val out = linkedMapOf("This phone" to Environment.getExternalStorageDirectory().path)
        if (Build.VERSION.SDK_INT >= 30) {
            for (v in c.getSystemService(StorageManager::class.java).storageVolumes) {
                val dir = v.directory
                if (dir != null && v.isRemovable && !v.isPrimary) out[v.getDescription(c)] = dir.path
            }
        }
        return out
    }

    private fun sha256(f: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(256 * 1024)
        f.inputStream().use {
            while (true) {
                val n = it.read(buffer)
                if (n < 0) break
                digest.update(buffer, 0, n)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }
}
