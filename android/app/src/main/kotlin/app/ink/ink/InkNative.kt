package app.ink.ink

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.Application
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.content.IntentCompat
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

    fun background(result: MethodChannel.Result, f: () -> Any?) {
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
                "installApk" -> background(result) { installApk(File(call.argument<String>("file")!!), call.argument<Boolean>("silent") == true) }
                "metered" -> result.success(metered())

                // --- games
                "games" -> background(result) { games(File(call.arguments as String)) }
                "launch" -> result.success(launch(call.arguments as String))

                else -> if (call.method.startsWith("pc")) PcGames.handle(app, call, result)
                else if (call.method.startsWith("web")) WebTabs.handle(call, result) else result.notImplemented()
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
        if (what == "allFiles") return allFiles(result)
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

    /** Android 11 and later have a settings page for this instead of a question. */
    private fun allFiles(result: MethodChannel.Result) {
        if (PcGames.mayReadFiles(app)) return result.success(true)
        if (Build.VERSION.SDK_INT < 30) {
            val a = activity ?: return result.success(false)
            val code = nextCode++
            permissionResults[code] = result
            return a.requestPermissions(arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE, Manifest.permission.WRITE_EXTERNAL_STORAGE), code)
        }
        val back = { _: Int, _: Intent? -> result.success(PcGames.mayReadFiles(app)) }
        val shown = forResult(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${app.packageName}")), back) ||
            forResult(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION), back)
        if (!shown) result.success(false)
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

    fun start(intent: Intent): Boolean = try {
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

    /**
     * Hands an update to Android's installer. On Android 12 and newer Ink may update itself
     * without a question; otherwise Android asks. [silent] is for while Ink is in the
     * background: where Android would ask, it leaves everything as it was ("skipped").
     */
    private fun installApk(f: File, silent: Boolean): String {
        val pm = app.packageManager
        if (!pm.canRequestPackageInstalls()) {
            if (silent) return "skipped"
            main.post { start(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${app.packageName}"))) }
            return "permission"
        }
        if (silent && (alwaysAsks || Build.VERSION.SDK_INT < Build.VERSION_CODES.S)) return "skipped"
        val installer = pm.packageInstaller
        // Ones left from an earlier try hold a copy of the update each.
        installer.mySessions.forEach { runCatching { installer.abandonSession(it.sessionId) } }
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(app.packageName)
        params.setSize(f.length())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { session ->
                session.openWrite("ink.apk", 0, f.length()).use { out ->
                    f.inputStream().use { it.copyTo(out, 256 * 1024) }
                    session.fsync(out)
                }
                val action = "${app.packageName}.INSTALL_$id"
                val receiver = object : BroadcastReceiver() {
                    override fun onReceive(context: Context, intent: Intent) = installResult(this, id, intent, silent)
                }
                ContextCompat.registerReceiver(app, receiver, IntentFilter(action), ContextCompat.RECEIVER_NOT_EXPORTED)
                // Android adds the result to this intent, so it has to be changeable.
                val mutable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
                val done = PendingIntent.getBroadcast(app, id, Intent(action).setPackage(app.packageName), PendingIntent.FLAG_UPDATE_CURRENT or mutable)
                session.commit(done.intentSender)
            }
        } catch (t: Throwable) {
            runCatching { installer.abandonSession(id) }
            throw t
        }
        return "started"
    }

    /** This device asks about every update, so trying it in the background is no use. */
    @Volatile
    private var alwaysAsks = false

    private fun installResult(receiver: BroadcastReceiver, id: Int, intent: Intent, silent: Boolean) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            val ask = IntentCompat.getParcelableExtra(intent, Intent.EXTRA_INTENT, Intent::class.java)
            if (silent || ask == null) {
                alwaysAsks = true
                app.unregisterReceiver(receiver)
                runCatching { app.packageManager.packageInstaller.abandonSession(id) }
            } else {
                start(ask)
            }
            return
        }
        app.unregisterReceiver(receiver)
        val why = when (status) {
            // You said no, or it worked (then Ink is already closed).
            PackageInstaller.STATUS_SUCCESS, PackageInstaller.STATUS_FAILURE_ABORTED -> return
            PackageInstaller.STATUS_FAILURE_CONFLICT, PackageInstaller.STATUS_FAILURE_INCOMPATIBLE ->
                "Android won’t put this update over the copy you have, because they were signed with different keys. Make a backup, uninstall Ink, then install the new version."
            PackageInstaller.STATUS_FAILURE_STORAGE -> "There isn’t enough free space for the update."
            else -> "Android couldn’t install the update."
        }
        send("installFailed", why)
    }

    private fun metered(): Boolean =
        app.getSystemService(ConnectivityManager::class.java)?.isActiveNetworkMetered ?: true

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
