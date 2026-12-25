package app.ink.pc;

import android.content.Context;

import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;

/** The engine's own files. They aren't in Ink's APK: PcEngine unpacks them here on first use. */
public final class EngineAssets {
    private EngineAssets() {}

    static File dir(Context context) {
        return new File(PcEngine.dir(context), "assets");
    }

    public static InputStream open(Context context, String path) throws IOException {
        return new FileInputStream(new File(dir(context), path));
    }

    /** The names in a folder, empty when [path] is a file. */
    public static String[] list(Context context, String path) {
        String[] names = new File(dir(context), path).list();
        return names != null ? names : new String[0];
    }
}
