package app.ink.ink

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

private fun channel(c: Context, id: String, name: String) {
    c.getSystemService(NotificationManager::class.java)
        .createNotificationChannel(NotificationChannel(id, name, NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) })
}

private fun openInk(c: Context): PendingIntent = PendingIntent.getActivity(
    c, 0, Intent(c, MainActivity::class.java).setAction(Intent.ACTION_MAIN), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
)

private fun Service.foreground(id: Int, n: Notification, type: Int) {
    try {
        if (Build.VERSION.SDK_INT >= 29) startForeground(id, n, type) else startForeground(id, n)
    } catch (e: IllegalStateException) {
        // Android 12 and later refuse this at some moments in the background; carry on without.
        Log.w("Ink", "could not go to the foreground", e)
    }
}

/** Starts [s], unless Android won't let a background app do that now. */
private fun begin(c: Context, s: Class<out Service>) {
    try {
        c.startForegroundService(Intent(c, s))
    } catch (e: IllegalStateException) {
        Log.w("Ink", "could not start ${s.simpleName}", e)
    }
}

/**
 * Keeps music playing with Ink in the background, with controls in the notification shade,
 * on the lock screen and on headphones. The songs themselves play in Dart (mpv); this shows
 * what's playing and passes the buttons on.
 */
class PlaybackService : Service() {
    private lateinit var session: MediaSession
    private val audio by lazy { getSystemService(AudioManager::class.java) }
    private var focused = false
    private var pausedByFocus = false
    private var listening = false
    private var started = false
    private val awake by lazy {
        getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "ink:music").apply { setReferenceCounted(false) }
    }
    private val art = Executors.newSingleThreadExecutor()
    private var artOf: String? = null
    private var artwork: Bitmap? = null

    private val focus by lazy {
        AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
            .setOnAudioFocusChangeListener({ change ->
                when (change) {
                    // A call or a voice message: carry on after it.
                    AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> if (now?.playing == true) {
                        pausedByFocus = true
                        command("pause")
                    }
                    AudioManager.AUDIOFOCUS_LOSS -> {
                        focused = false
                        pausedByFocus = false
                        command("pause")
                    }
                    AudioManager.AUDIOFOCUS_GAIN -> if (pausedByFocus) {
                        pausedByFocus = false
                        command("play")
                    }
                }
            }, Handler(Looper.getMainLooper()))
            .build()
    }

    /** Headphones were unplugged: don't carry on out loud. */
    private val noisy = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) = command("pause")
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        running = this
        channel(this, CHANNEL, "Music")
        session = MediaSession(this, "Ink").apply {
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() = command("play")
                override fun onPause() = command("pause")
                override fun onSkipToNext() = command("next")
                override fun onSkipToPrevious() = command("previous")
                override fun onStop() = command("stop")
                override fun onSeekTo(pos: Long) = InkNative.send("mediaSeek", pos)
            })
            setSessionActivity(openInk(this@PlaybackService))
            isActive = true
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        intent?.action?.let(::command)
        // Android wants the notification up straight away, whatever happens next.
        foreground(ID, notification(), if (Build.VERSION.SDK_INT >= 29) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK else 0)
        started = true
        if (now == null) stopSelf() else show()
        return START_NOT_STICKY
    }

    /** Swiped away from the recent apps while paused: nothing left to keep. */
    override fun onTaskRemoved(rootIntent: Intent?) {
        if (now?.playing != true) stopSelf()
    }

    override fun onDestroy() {
        running = null
        if (listening) unregisterReceiver(noisy)
        if (awake.isHeld) awake.release()
        audio.abandonAudioFocusRequest(focus)
        session.release()
        art.shutdown()
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    private fun show() {
        val s = now ?: return
        if (s.playing && !focused) focused = audio.requestAudioFocus(focus) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        if (s.playing != listening) {
            listening = s.playing
            if (listening) registerReceiver(noisy, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)) else unregisterReceiver(noisy)
        }
        // Finding and opening the next song needs the phone awake, not just the speaker.
        if (s.playing || s.loading) awake.acquire(30 * 60_000L) else if (awake.isHeld) awake.release()
        if (s.art != artOf) {
            artOf = s.art
            artwork = null
            s.art?.let(::loadArt)
        }
        session.setMetadata(
            MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, s.title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, s.artist)
                .putString(MediaMetadata.METADATA_KEY_ALBUM, s.album)
                .putLong(MediaMetadata.METADATA_KEY_DURATION, s.duration)
                .apply { artwork?.let { putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, it) } }
                .build(),
        )
        session.setPlaybackState(
            PlaybackState.Builder()
                .setActions(
                    PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE or PlaybackState.ACTION_STOP or
                        PlaybackState.ACTION_SKIP_TO_NEXT or PlaybackState.ACTION_SKIP_TO_PREVIOUS or PlaybackState.ACTION_SEEK_TO,
                )
                .setState(
                    when {
                        s.loading -> PlaybackState.STATE_BUFFERING
                        s.playing -> PlaybackState.STATE_PLAYING
                        else -> PlaybackState.STATE_PAUSED
                    },
                    s.position, if (s.playing && !s.loading) s.speed else 0f,
                )
                .build(),
        )
        val n = notification()
        if (s.playing || s.loading) {
            foreground(ID, n, if (Build.VERSION.SDK_INT >= 29) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK else 0)
        } else {
            // Paused: the notification stays, but can be swiped away.
            stopForeground(STOP_FOREGROUND_DETACH)
            getSystemService(NotificationManager::class.java).notify(ID, n)
        }
    }

    private fun button(command: String): PendingIntent = PendingIntent.getForegroundService(
        this, command.hashCode(), Intent(this, PlaybackService::class.java).setAction(command), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun action(icon: Int, label: String, command: String) =
        Notification.Action.Builder(Icon.createWithResource(this, icon), label, button(command)).build()

    private fun notification(): Notification {
        val s = now
        val playing = s?.playing == true || s?.loading == true
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_ink)
            .setContentTitle(s?.title ?: "Ink")
            .setContentText(s?.artist)
            .setLargeIcon(artwork)
            .setContentIntent(openInk(this))
            .setDeleteIntent(button("stop"))
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOnlyAlertOnce(true)
            .setOngoing(playing)
            .addAction(action(android.R.drawable.ic_media_previous, "Previous", "previous"))
            .addAction(
                if (playing) action(android.R.drawable.ic_media_pause, "Pause", "pause") else action(android.R.drawable.ic_media_play, "Play", "play"),
            )
            .addAction(action(android.R.drawable.ic_media_next, "Next", "next"))
            .setStyle(Notification.MediaStyle().setMediaSession(session.sessionToken).setShowActionsInCompactView(0, 1, 2))
            .build()
    }

    private fun loadArt(from: String) = art.execute {
        val b = runCatching {
            if (from.startsWith("http")) {
                val c = URL(from).openConnection() as HttpURLConnection
                c.connectTimeout = 10_000
                c.readTimeout = 10_000
                c.inputStream.use(BitmapFactory::decodeStream)
            } else {
                BitmapFactory.decodeFile(from)
            }
        }.getOrNull()?.let { if (it.width > 640) Bitmap.createScaledBitmap(it, 640, 640 * it.height / it.width, true) else it } ?: return@execute
        Handler(Looper.getMainLooper()).post {
            if (artOf == from && running === this) {
                artwork = b
                show()
            }
        }
    }

    private fun command(c: String) = InkNative.send("mediaCommand", c)

    class Now(m: Map<*, *>) {
        val title = m["title"] as? String ?: ""
        val artist = m["artist"] as? String ?: ""
        val album = m["album"] as? String
        val art = m["art"] as? String
        val playing = m["playing"] == true
        val loading = m["loading"] == true
        val position = (m["position"] as? Number)?.toLong() ?: 0
        val duration = (m["duration"] as? Number)?.toLong() ?: 0
        val speed = (m["speed"] as? Number)?.toFloat() ?: 1f
    }

    companion object {
        private const val CHANNEL = "music"
        private const val ID = 1
        private var now: Now? = null
        private var running: PlaybackService? = null

        fun update(c: Context, m: Map<*, *>) {
            val s = Now(m)
            now = s
            val r = running
            when {
                r != null -> r.show()
                s.playing || s.loading -> begin(c, PlaybackService::class.java)
            }
        }

        fun stop(c: Context) {
            now = null
            // One still starting stops itself; stopping it before then would crash Ink.
            if (running?.started == true) c.stopService(Intent(c, PlaybackService::class.java))
        }
    }
}

/** Keeps downloads going with Ink in the background, and shows how far they are. */
class DownloadService : Service() {
    private val awake by lazy {
        getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "ink:downloads").apply { setReferenceCounted(false) }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        running = this
        channel(this, CHANNEL, "Downloads")
        foreground(ID, notification(), if (Build.VERSION.SDK_INT >= 29) ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC else 0)
        if (active == 0) stopSelf()
        return START_NOT_STICKY
    }

    private fun show() {
        // Renewed about once a second while something downloads, so it can't be left held.
        awake.acquire(60_000)
        getSystemService(NotificationManager::class.java).notify(ID, notification())
    }

    private fun notification(): Notification = Notification.Builder(this, CHANNEL)
        .setSmallIcon(R.drawable.ic_stat_ink)
        .setContentTitle(if (active == 1) "Downloading" else "Downloading $active files")
        .setContentText(text)
        .setProgress(100, percent.coerceAtLeast(0), percent < 0)
        .setContentIntent(openInk(this))
        .setOnlyAlertOnce(true)
        .setOngoing(true)
        .build()

    /** Android 15 gives an app six hours of this a day; the download resumes when Ink is opened. */
    override fun onTimeout(startId: Int, fgsType: Int) = stopSelf()

    override fun onDestroy() {
        running = null
        if (awake.isHeld) awake.release()
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL = "downloads"
        private const val ID = 2
        private var active = 0
        private var text = ""
        private var percent = -1
        private var running: DownloadService? = null

        fun update(c: Context, active: Int, text: String, percent: Int) {
            val starting = this.active > 0 && running == null
            this.active = active
            this.text = text
            this.percent = percent
            when {
                // One still starting stops itself; stopping it before then would crash Ink.
                active == 0 -> if (running != null) c.stopService(Intent(c, DownloadService::class.java))
                running != null -> running!!.show()
                starting && System.currentTimeMillis() - begunAt < 10_000 -> Unit
                else -> {
                    begunAt = System.currentTimeMillis()
                    begin(c, DownloadService::class.java)
                }
            }
        }

        private var begunAt = 0L
    }
}
