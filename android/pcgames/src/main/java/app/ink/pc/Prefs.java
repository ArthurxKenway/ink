package app.ink.pc;

import android.content.Context;
import android.content.SharedPreferences;

import com.winlator.core.FileUtils;

import java.io.File;

/**
 * The engine's small settings. A process keeps a copy of a whole settings file in memory and
 * writes all of it back, so the game's process and Ink's must not share one.
 */
public final class Prefs {
    private static String name;

    private Prefs() {}

    public static synchronized SharedPreferences getDefaultSharedPreferences(Context context) {
        if (name == null) name = FileUtils.readString(new File("/proc/self/cmdline")).trim().endsWith(":pc") ? "pc_game" : "pc_ink";
        return context.getSharedPreferences(name, Context.MODE_PRIVATE);
    }
}
