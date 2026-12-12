package android.os;

import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;

/** Runs posted work on one shared background thread (there is no UI thread on the desktop). */
public class Handler {
    private static final ScheduledExecutorService MAIN = Executors.newSingleThreadScheduledExecutor(r -> {
        Thread t = new Thread(r, "ink-bridge-main-looper");
        t.setDaemon(true);
        return t;
    });

    public Handler() {}
    public Handler(Looper looper) {}

    public final boolean post(Runnable r) { MAIN.execute(r); return true; }
    public final boolean postDelayed(Runnable r, long delayMillis) { MAIN.schedule(r, delayMillis, TimeUnit.MILLISECONDS); return true; }
    public final void removeCallbacksAndMessages(Object token) {}
    public final void removeCallbacks(Runnable r) {}
}
