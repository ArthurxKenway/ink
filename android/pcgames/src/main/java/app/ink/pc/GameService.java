package app.ink.pc;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import android.util.Log;

import com.winlator.R;
import com.winlator.XServerDisplayActivity;

/** Tells Android a game is open, so it isn't closed to free memory while you answer a message. */
public final class GameService extends Service {
    private static final String CHANNEL = "pc-game";

    public static void start(Context c, String name) {
        try {
            c.startForegroundService(new Intent(c, GameService.class).putExtra("name", name));
        }
        catch (IllegalStateException e) {
            Log.w("InkPc", "no foreground service now", e);
        }
    }

    public static void stop(Context c) {
        c.stopService(new Intent(c, GameService.class));
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        NotificationChannel channel = new NotificationChannel(CHANNEL, "PC game", NotificationManager.IMPORTANCE_LOW);
        channel.setShowBadge(false);
        getSystemService(NotificationManager.class).createNotificationChannel(channel);
        // The game's window is the only one of its kind, so this brings back the one that's open.
        PendingIntent back = PendingIntent.getActivity(this, 0, new Intent(this, XServerDisplayActivity.class), PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        String name = intent != null ? intent.getStringExtra("name") : null;
        Notification n = new Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.icon_notification)
            .setContentTitle(name != null ? name : "PC game")
            .setContentText("Paused while you’re away. Tap to go back to it.")
            .setContentIntent(back)
            .setOngoing(true)
            .build();
        try {
            if (Build.VERSION.SDK_INT >= 34) startForeground(7301, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE);
            else startForeground(7301, n);
        }
        catch (IllegalStateException | SecurityException e) {
            Log.w("InkPc", "could not go to the foreground", e);
            stopSelf();
        }
        return START_NOT_STICKY;
    }
}
