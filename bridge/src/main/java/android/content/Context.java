package android.content;

import app.ink.bridge.compat.AndroidHost;

import java.io.File;

/** Desktop stand-in for android.content.Context: files and preferences live under the bridge data dir. */
public class Context {
    public static final int MODE_PRIVATE = 0;
    public static final int MODE_APPEND = 0x8000;

    public SharedPreferences getSharedPreferences(String name, int mode) { return AndroidHost.preferences(name); }
    public boolean deleteSharedPreferences(String name) { return false; }
    public File getCacheDir() { return AndroidHost.dir("cache"); }
    public File getCodeCacheDir() { return AndroidHost.dir("cache"); }
    public File getExternalCacheDir() { return AndroidHost.dir("cache"); }
    public File getFilesDir() { return AndroidHost.dir("files"); }
    public File getNoBackupFilesDir() { return AndroidHost.dir("files"); }
    public File getExternalFilesDir(String type) { return AndroidHost.dir(type == null ? "files" : "files/" + type); }
    public File getDataDir() { return AndroidHost.dataDir(); }
    public File getDir(String name, int mode) { return AndroidHost.dir("app_" + name); }
    public File getDatabasePath(String name) { return new File(AndroidHost.dir("databases"), name); }
    public String getPackageName() { return "app.ink.bridge"; }
    public Context getApplicationContext() { return AndroidHost.application(); }
    public Object getSystemService(String name) { return null; }
    public ClassLoader getClassLoader() { return Context.class.getClassLoader(); }
}
