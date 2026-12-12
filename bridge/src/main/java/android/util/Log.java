package android.util;

/** Extension logs go to stderr so they end up in Ink's bridge log, never on stdout. */
public final class Log {
    public static final int VERBOSE = 2, DEBUG = 3, INFO = 4, WARN = 5, ERROR = 6, ASSERT = 7;
    private static final boolean VERBOSE_ENABLED = System.getenv("INK_BRIDGE_VERBOSE") != null;

    private Log() {}

    private static int print(int level, String tag, String msg, Throwable tr) {
        if (level < INFO && !VERBOSE_ENABLED) return 0;
        char p = "VVVDIWEA".charAt(Math.max(0, Math.min(7, level)));
        System.err.println("[ext " + p + "/" + tag + "] " + msg);
        if (tr != null) tr.printStackTrace(System.err);
        return 0;
    }

    public static int v(String tag, String msg) { return print(VERBOSE, tag, msg, null); }
    public static int v(String tag, String msg, Throwable tr) { return print(VERBOSE, tag, msg, tr); }
    public static int d(String tag, String msg) { return print(DEBUG, tag, msg, null); }
    public static int d(String tag, String msg, Throwable tr) { return print(DEBUG, tag, msg, tr); }
    public static int i(String tag, String msg) { return print(INFO, tag, msg, null); }
    public static int i(String tag, String msg, Throwable tr) { return print(INFO, tag, msg, tr); }
    public static int w(String tag, String msg) { return print(WARN, tag, msg, null); }
    public static int w(String tag, String msg, Throwable tr) { return print(WARN, tag, msg, tr); }
    public static int w(String tag, Throwable tr) { return print(WARN, tag, "", tr); }
    public static int e(String tag, String msg) { return print(ERROR, tag, msg, null); }
    public static int e(String tag, String msg, Throwable tr) { return print(ERROR, tag, msg, tr); }
    public static int wtf(String tag, String msg) { return print(ASSERT, tag, msg, null); }
    public static int wtf(String tag, String msg, Throwable tr) { return print(ASSERT, tag, msg, tr); }
    public static int println(int priority, String tag, String msg) { return print(priority, tag, msg, null); }
    public static boolean isLoggable(String tag, int level) { return level >= INFO || VERBOSE_ENABLED; }

    public static String getStackTraceString(Throwable tr) {
        if (tr == null) return "";
        java.io.StringWriter sw = new java.io.StringWriter();
        tr.printStackTrace(new java.io.PrintWriter(sw));
        return sw.toString();
    }
}
