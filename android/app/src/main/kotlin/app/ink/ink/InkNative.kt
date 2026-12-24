package app.ink.ink

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.Application
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import app.ink.bridge.InkBridge
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** Lets other apps (the installer, video players) open files Ink hands them. */
class InkFiles : FileProvider()

/** What the Dart side asks Android for, over one method channel. See lib/platform/android_native.dart. */
@SuppressLint("StaticFieldLeak") // the activity is let go of in detach()
object InkNative {
    private val main = Handler(Looper.getMainLooper())
    private val work = Executors.newCachedThreadPool()
    private var channel: MethodChannel? = null
    private var engine: FlutterEngine? = null
    var activity: Activity? = null
        private set
    private lateinit var app: Application

    fun attach(a: Activity, e: FlutterEngine) {
        activity = a
        app = a.application
        if (engine === e) return
        engine = e
        channel = MethodChannel(e.dartExecutor.binaryMessenger, "app.ink/native").apply { setMethodCallHandler(::handle) }
        e.platformViewsController.registry.registerViewFactory("app.ink/web", WebTabs.Factory)
        InkBridge.onLog = { send("bridgeLog", it) }
    }

    fun detach(a: Activity) {
        if (activity === a) activity = null
    }

    /** Calls Dart. Safe from any thread. */
    fun send(method: String, args: Any?) {
        main.post { channel?.invokeMethod(method, args) }
    }

    private fun background(result: MethodChannel.Result, f: () -> Any?) {
        work.execute {
            try {
                val r = f()
                main.post { result.success(r) }
            } catch (t: Throwable) {
                main.post { result.error("failed", t.message ?: t.javaClass.simpleName, null) }
            }
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "info" -> result.success(
                    mapOf(
                        "libs" to app.applicationInfo.nativeLibraryDir,
                        "sdk" to Build.VERSION.SDK_INT,
                        "downloads" to Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS).path,
                        "music" to Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC).path,
                        "cache" to app.cacheDir.path,
                        "certificates" to certificates(),
                        "version" to app.packageManager.getPackageInfo(app.packageName, 0).versionName,
                    ),
                )

                "links" -> {
                    linksReady = true
                    result.success(links.toList())
                    links.clear()
                }

                // --- extensions
                "bridgeStart" -> background(result) {
                    InkBridge.start(
                        app,
                        File(call.argument<String>("data")!!),
                        call.argument<String>("token")!!,
                        call.argument<String>("dns"),
                        call.argument<Boolean>("split") == true,
                    )
                }
                "bridgeStop" -> background(result) { InkBridge.stop() }

                // --- music
                "ytRun" -> background(result) {
                    YtDlp.run(app, call.argument<Int>("id")!!, call.argument<String>("exe")!!, call.argument<List<String>>("args")!!)
                }
                "ytKill" -> {
                    YtDlp.kill(call.arguments as Int)
                    result.success(null)
                }
                "media" -> {
                    PlaybackService.update(app, call.arguments as Map<*, *>)
                    result.success(null)
                }
                "mediaStop" -> {
                    PlaybackService.stop(app)
                    result.success(null)
                }

                // --- downloads
                "downloads" -> {
                    DownloadService.update(app, call.argument<Int>("active") ?: 0, call.argument<String>("text") ?: "", call.argument<Int>("percent") ?: -1)
                    result.success(null)
                }

                // --- files and permissions
                "allow" -> allow(call.arguments as String, result)
                "save" -> save(call.argument("name")!!, call.argument("bytes")!!, result)
                "open" -> result.success(open(File(call.arguments as String)))
                "installApk" -> result.success(installApk(File(call.arguments as String)))

                // --- games
                "games" -> background(result) { games(File(call.arguments as String)) }
                "launch" -> result.success(launch(call.arguments as String))

                else -> if (call.method.startsWith("web")) WebTabs.handle(call, result) else result.notImplemented()
            }
        } catch (t: Throwable) {
            result.error("failed", t.message ?: t.javaClass.simpleName, null)
        }
    }

    // ------------------------------------------------------------ links

    private val links = mutableListOf<String>()
    private var linksReady = false

    /** Ink was opened by a magnet: or ink: link, or a .torrent file. */
    fun opened(context: Context, intent: Intent?) {
        val uri = intent?.takeIf { it.action == Intent.ACTION_VIEW }?.data ?: return
        if (uri.scheme == "magnet" || uri.scheme == "ink") {
            link(uri.toString())
        } else if (uri.scheme == "content") {
            val resolver = context.applicationContext.contentResolver
            work.execute {
                runCatching {
                    val f = File(context.cacheDir, "opened-${System.currentTimeMillis()}.torrent")
                    resolver.openInputStream(uri)!!.use { i -> f.outputStream().use { o -> i.copyTo(o) } }
                    main.post { link("torrent-file:${f.path}") }
                }
            }
        }
    }

    private fun link(l: String) {
        if (linksReady) send("link", l) else links += l
    }

    // ------------------------------------------------------------ permissions

    private var nextCode = 7100
    private val permissionResults = HashMap<Int, MethodChannel.Result>()
    private val activityResults = HashMap<Int, (Int, Intent?) -> Unit>()

    private fun allow(what: String, result: MethodChannel.Result) {
        val permission = when (what) {
            "notifications" -> if (Build.VERSION.SDK_INT >= 33) Manifest.permission.POST_NOTIFICATIONS else null
            "music" -> if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_AUDIO else Manifest.permission.READ_EXTERNAL_STORAGE
            // Android 11 and later let an app save to Download without asking.
            "downloads" -> if (Build.VERSION.SDK_INT <= 29) Manifest.permission.WRITE_EXTERNAL_STORAGE else null
            else -> null
        }
        if (permission == null || app.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) return result.success(true)
        val a = activity ?: return result.success(false)
        val code = nextCode++
        permissionResults[code] = result
        a.requestPermissions(arrayOf(permission), code)
    }

    fun permissionResult(code: Int, grants: IntArray): Boolean {
        val r = permissionResults.remove(code) ?: return false
        r.success(grants.isNotEmpty() && grants.all { it == PackageManager.PERMISSION_GRANTED })
        return true
    }

    fun forResult(intent: Intent, done: (Int, Intent?) -> Unit): Boolean {
        val a = activity ?: return false
        val code = nextCode++
        activityResults[code] = done
        return try {
            @Suppress("DEPRECATION")
            a.startActivityForResult(intent, code)
            true
        } catch (_: ActivityNotFoundException) {
            activityResults.remove(code)
            false
        }
    }

    fun activityResult(code: Int, status: Int, data: Intent?): Boolean {
        (activityResults.remove(code) ?: return false)(status, data)
        return true
    }

    // ------------------------------------------------------------ files

    private fun mime(name: String): String =
        MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase()) ?: "application/octet-stream"

    /** Asks where to save, then writes [bytes] there. Answers false when it's cancelled. */
    private fun save(name: String, bytes: ByteArray, result: MethodChannel.Result) {
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(mime(name))
            .putExtra(Intent.EXTRA_TITLE, name)
        val shown = forResult(intent) { status, data ->
            val uri = data?.data
            if (status != Activity.RESULT_OK || uri == null) {
                result.success(false)
            } else {
                background(result) {
                    app.contentResolver.openOutputStream(uri, "wt")!!.use { it.write(bytes) }
                    true
                }
            }
        }
        if (!shown) result.error("failed", "This device has no file picker to save with.", null)
    }

    private fun shared(f: File): Uri = FileProvider.getUriForFile(app, "${app.packageName}.files", f)

    private fun start(intent: Intent): Boolean = try {
        (activity ?: app).startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (_: ActivityNotFoundException) {
        false
    }

    /** Opens a file in the app for it, or the Downloads list for a folder. */
    private fun open(f: File): Boolean {
        if (!f.exists()) return false
        if (f.isDirectory) return start(Intent(android.app.DownloadManager.ACTION_VIEW_DOWNLOADS))
        val view = Intent(Intent.ACTION_VIEW).setDataAndType(shared(f), mime(f.name)).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return start(Intent.createChooser(view, f.name))
    }

    /** Hands an update to Android's installer, which asks you first. */
    private fun installApk(f: File): String {
        if (!app.packageManager.canRequestPackageInstalls()) {
            start(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${app.packageName}")))
            return "permission"
        }
        val ok = start(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(shared(f), "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
        )
        return if (ok) "started" else "failed"
    }

    /** Android keeps its trusted certificates one per file; aria2 wants them in one. */
    private fun certificates(): String? = runCatching {
        val dir = listOf("/apex/com.android.conscrypt/cacerts", "/system/etc/security/cacerts").map(::File).first { !it.list().isNullOrEmpty() }
        val out = File(app.filesDir, "certificates.pem")
        val text = StringBuilder()
        for (f in dir.listFiles()!!.sortedBy { it.name }) {
            val pem = f.readText()
            val a = pem.indexOf(BEGIN)
            val b = pem.indexOf(END)
            if (a >= 0 && b > a) text.append(pem, a, b + END.length).append('\n')
        }
        out.writeText(text.toString())
        out.path
    }.getOrNull()

    private const val BEGIN = "-----BEGIN CERTIFICATE-----"
    private const val END = "-----END CERTIFICATE-----"

    // ------------------------------------------------------------ games

    @Suppress("DEPRECATION")
    private fun games(icons: File): List<Map<String, Any?>> {
        icons.mkdirs()
        val pm = app.packageManager
        val launchable = pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0)
        return launchable.map { it.activityInfo.applicationInfo }.distinctBy { it.packageName }
            .filter { it.category == ApplicationInfo.CATEGORY_GAME || it.flags and ApplicationInfo.FLAG_IS_GAME != 0 }
            .map {
                val icon = File(icons, "${it.packageName}.png")
                if (!icon.isFile) runCatching {
                    val b = Bitmap.createBitmap(ICON, ICON, Bitmap.Config.ARGB_8888)
                    it.loadIcon(pm).apply { setBounds(0, 0, ICON, ICON) }.draw(Canvas(b))
                    icon.outputStream().use { o -> b.compress(Bitmap.CompressFormat.PNG, 100, o) }
                }
                mapOf("id" to it.packageName, "name" to it.loadLabel(pm).toString(), "icon" to icon.path.takeIf { icon.isFile })
            }
    }

    private const val ICON = 384

    private fun launch(pkg: String): Boolean =
        app.packageManager.getLaunchIntentForPackage(pkg)?.let(::start) ?: false
}
