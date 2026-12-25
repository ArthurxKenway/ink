package app.ink.pc;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;
import android.os.SystemClock;
import android.view.Display;
import android.view.WindowManager;

import com.winlator.core.Callback;
import com.winlator.core.FileUtils;
import com.winlator.widget.LogView;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.IOException;

/** One time a game is open: what it is, how long it was played, and how it ended. */
public final class GameSession {
    /** The button layout that acts as an Xbox controller, which most games understand. */
    private static final int CONTROLLER = 3;

    public final String id;
    public final String name;
    public final int accent;
    private final Context context;
    private final SharedPreferences preferences;
    private long since;
    private long played;
    private volatile boolean shown;

    public GameSession(Context context, Intent intent) {
        this.context = context.getApplicationContext();
        preferences = Prefs.getDefaultSharedPreferences(context);
        remember(intent.getBooleanExtra("log", false));
        id = intent.getStringExtra("game_id");
        name = intent.getStringExtra("game_name");
        accent = intent.getIntExtra("accent", 0xffff5a36) | 0xff000000;
        if (isValid()) {
            PcEngine.setRunning(this.context, id);
            write(-1, false);
        }
    }

    /** What a log needs besides the engine's own words: the phone, the settings, and what goes wrong in Ink. */
    public void startLog(Callback<String> log, String settings) {
        log.call("[Ink] "+Build.MANUFACTURER+" "+Build.MODEL+", Android "+Build.VERSION.RELEASE+" ("+Build.VERSION.SDK_INT+")");
        try {
            log.call("[Ink] "+PcEngine.device(context));
        }
        catch (Exception e) {
            log.call("[Ink] couldn't read the graphics chip: "+e);
        }
        if (settings != null) {
            for (String line : FileUtils.readString(new File(settings)).split("\n")) if (line.contains("=")) log.call("[Ink] "+line);
        }
        try {
            // Android only gives an app its own messages. It writes to the file itself, so what it
            // says about a crash gets there even though this process is gone by then.
            new ProcessBuilder("logcat", "-v", "time", "-T", "1", "*:W")
                .redirectErrorStream(true)
                .redirectOutput(ProcessBuilder.Redirect.appendTo(LogView.getLogFile()))
                .start();
        }
        catch (IOException e) {
            log.call("[Ink] no messages from Android: "+e);
        }
    }

    private void remember(boolean log) {
        SharedPreferences.Editor edit = preferences.edit()
            .putBoolean("enable_wine_debug", log)
            .putInt("box64_logs", log ? 1 : 0)
            .putBoolean("save_logs_to_file", log);
        String engine = FileUtils.readString(new File(PcEngine.dir(context), "version"));
        if (!engine.equals(preferences.getString("ink_engine", ""))) {
            // Unpacked anew since: what was put where in the old one no longer holds.
            edit.putString("ink_engine", engine).remove("current_box64_version").remove("current_graphics_driver").remove("box64_version");
        }
        edit.commit();
    }

    public boolean isValid() {
        return id != null;
    }

    /** Which on-screen buttons to start with: yours, or a controller unless a real one is connected. */
    public int layout(String chosen, boolean hasController) {
        if (!chosen.isEmpty()) {
            try {
                return Integer.parseInt(chosen);
            }
            catch (NumberFormatException e) {
                return 0;
            }
        }
        if (hasController) return 0;
        return preferences.getInt("ink_layout_"+id, CONTROLLER);
    }

    public void rememberLayout(int layout) {
        preferences.edit().putInt("ink_layout_"+id, layout).apply();
    }

    /** Asks for the screen's highest refresh rate at the size it's using. */
    public void useFastestScreen(Activity activity) {
        WindowManager.LayoutParams p = activity.getWindow().getAttributes();
        if (Build.VERSION.SDK_INT >= 28) p.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
        Display display = activity.getWindowManager().getDefaultDisplay();
        Display.Mode now = display.getMode();
        Display.Mode best = now;
        for (Display.Mode m : display.getSupportedModes()) {
            if (m.getPhysicalWidth() == now.getPhysicalWidth() && m.getPhysicalHeight() == now.getPhysicalHeight() && m.getRefreshRate() > best.getRefreshRate()) best = m;
        }
        p.preferredDisplayModeId = best.getModeId();
        activity.getWindow().setAttributes(p);
    }

    public void shown() {
        shown = true;
    }

    public boolean isShown() {
        return shown;
    }

    public synchronized void resumed() {
        if (since == 0) since = SystemClock.elapsedRealtime();
    }

    public synchronized void paused() {
        if (since != 0) played += SystemClock.elapsedRealtime() - since;
        since = 0;
        // Written each time, so the hours count even if Android closes the game later.
        write(-1, false);
    }

    /** With the program's exit code, and whether it was you who closed it. */
    public synchronized void ended(int status, boolean byYou) {
        if (since != 0) played += SystemClock.elapsedRealtime() - since;
        since = 0;
        write(Math.max(0, status), byYou);
        // From here on Ink may take it as closed, even while the last of it is still ending.
        PcEngine.setRunning(context, null);
    }

    private void write(int status, boolean byYou) {
        try {
            JSONObject o = new JSONObject();
            o.put("id", id);
            o.put("seconds", played / 1000);
            o.put("shown", shown);
            o.put("ended", status >= 0);
            o.put("byYou", byYou);
            o.put("status", status);
            FileUtils.writeString(new File(PcEngine.dir(context), "last.json"), o.toString());
        }
        catch (JSONException e) {
            // Nothing in it can fail to be written.
        }
    }

    /** Ends what the game left running, then this process, so nothing of it stays in memory. */
    public void close() {
        PcEngine.killPrograms();
        new Handler(Looper.getMainLooper()).postDelayed(() -> {
            PcEngine.killPrograms();
            Process.killProcess(Process.myPid());
        }, 700);
    }
}
