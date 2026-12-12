package app.ink.bridge.compat;

import android.app.Application;
import android.content.SharedPreferences;

import java.io.File;
import java.util.concurrent.ConcurrentHashMap;

/** Process-wide state behind the android.* stubs. Set up once by the bridge at startup. */
public final class AndroidHost {
    private AndroidHost() {}

    private static volatile File dataDir = new File(System.getProperty("java.io.tmpdir"), "ink-bridge");
    private static volatile Application application;
    private static final ConcurrentHashMap<String, FilePreferences> PREFS = new ConcurrentHashMap<>();

    public static void init(File data) {
        dataDir = data;
        application = new Application();
    }

    public static File dataDir() { return dataDir; }

    public static File dir(String name) {
        File f = new File(dataDir, name);
        //noinspection ResultOfMethodCallIgnored
        f.mkdirs();
        return f;
    }

    public static Application application() {
        Application app = application;
        if (app == null) {
            synchronized (AndroidHost.class) {
                if (application == null) application = new Application();
                app = application;
            }
        }
        return app;
    }

    public static SharedPreferences preferences(String name) {
        String safe = name.replaceAll("[^A-Za-z0-9._-]", "_");
        return PREFS.computeIfAbsent(safe, n -> new FilePreferences(new File(dir("prefs"), n + ".json")));
    }
}
