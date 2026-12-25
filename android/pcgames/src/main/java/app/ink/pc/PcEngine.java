package app.ink.pc;

import android.app.ActivityManager;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Environment;
import android.os.Process;
import android.os.storage.StorageManager;
import android.os.storage.StorageVolume;
import android.system.Os;
import android.system.OsConstants;


import com.winlator.XServerDisplayActivity;
import com.winlator.container.Container;
import com.winlator.container.ContainerManager;
import com.winlator.core.FileUtils;
import com.winlator.core.GPUHelper;
import com.winlator.core.TarCompressorUtils;
import com.winlator.xenvironment.RootFS;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.BufferedInputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Enumeration;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/** Everything Ink asks of the engine that runs Windows games. Slow: call it off the main thread. */
public final class PcEngine {
    /** Which engine files this build of Ink goes with. A change here means a new download. */
    private static final String VERSION = "11.3-1";
    /** The number Winlator gives this set of Linux files. */
    private static final int ROOTFS_VERSION = 24;
    private static final String SHARED = "Ink";

    public interface Progress {
        void at(double fraction);
    }

    private PcEngine() {}

    // ------------------------------------------------------------ where things are

    public static File dir(Context context) {
        File dir = new File(context.getFilesDir(), "pc");
        dir.mkdirs();
        return dir;
    }

    /** Games copied into Ink, which is faster to load from than shared storage. */
    public static File gamesDir(Context context) {
        File dir = new File(dir(context), "games");
        dir.mkdirs();
        return dir;
    }

    private static File library(Context context, String name) {
        return new File(context.getApplicationInfo().nativeLibraryDir, name);
    }

    /** What to put before a program of the engine's to start it. See inkexec.c. */
    public static String loader(Context context) {
        return library(context, "libinkld.so")+" --preload "+library(context, "libinkexec.so");
    }

    // ------------------------------------------------------------ this device

    /** Why this device can't run PC games, or null when it can. */
    public static String unsupported(Context context) {
        if (!Arrays.asList(Build.SUPPORTED_64_BIT_ABIS).contains("arm64-v8a") || !library(context, "libinkld.so").isFile())
            return "PC games need a phone or tablet with a 64-bit ARM processor.";
        if (Os.sysconf(OsConstants._SC_PAGESIZE) != 4096)
            return "This device uses 16 KB memory pages, which the Windows engine can’t run on yet.";
        if (!context.getFilesDir().getAbsolutePath().equals("/data/user/0/app.ink.ink/files") && !context.getFilesDir().getAbsolutePath().equals("/data/data/app.ink.ink/files"))
            return "PC games only work in the device owner’s profile, not in a work profile or for a second user.";
        return null;
    }

    public static JSONObject device(Context context) throws JSONException {
        ActivityManager.MemoryInfo memory = new ActivityManager.MemoryInfo();
        context.getSystemService(ActivityManager.class).getMemoryInfo(memory);
        JSONObject o = new JSONObject();
        o.put("gpu", GPUHelper.glGetRenderer(context));
        o.put("adreno", GPUHelper.getAdrenoModelId(context));
        int vulkan = GPUHelper.vkGetApiVersion();
        o.put("vulkan", GPUHelper.vkVersionMajor(vulkan) * 100 + GPUHelper.vkVersionMinor(vulkan));
        o.put("ram", memory.totalMem / (1024 * 1024));
        o.put("model", Build.MANUFACTURER+" "+Build.MODEL);
        o.put("chip", Build.VERSION.SDK_INT >= 31 ? Build.SOC_MODEL : Build.HARDWARE);
        o.put("free", dir(context).getUsableSpace());
        return o;
    }

    // ------------------------------------------------------------ setting up

    public static boolean installed(Context context) {
        return FileUtils.readString(new File(dir(context), "version")).startsWith(VERSION+" ") && RootFS.find(context).isValid();
    }

    /** Unpacks the engine from Winlator's own APK. Keeps the Windows folders and saves of an older one. */
    public static void install(Context context, File apk, Progress progress) throws IOException {
        stop(context);
        File version = new File(dir(context), "version");
        version.delete();

        RootFS rootFS = RootFS.find(context);
        File root = rootFS.getRootDir();
        File[] old = root.listFiles();
        if (old != null) for (File f : old) if (!f.getName().equals("home")) FileUtils.delete(f);
        root.mkdirs();
        File assets = EngineAssets.dir(context);
        FileUtils.delete(assets);

        try (ZipFile zip = new ZipFile(apk)) {
            long total = 0;
            ZipEntry linux = null;
            List<ZipEntry> files = new ArrayList<>();
            for (Enumeration<? extends ZipEntry> e = zip.entries(); e.hasMoreElements(); ) {
                ZipEntry entry = e.nextElement();
                if (!entry.getName().startsWith("assets/") || entry.isDirectory()) continue;
                total += entry.getSize();
                if (entry.getName().equals("assets/rootfs.tzst")) linux = entry;
                else files.add(entry);
            }
            if (linux == null) throw new IOException("The download has no engine in it.");

            Counter counter = new Counter(total, progress);
            String inside = assets.getCanonicalPath()+File.separator;
            for (ZipEntry entry : files) {
                File out = new File(assets, entry.getName().substring("assets/".length()));
                if (!out.getCanonicalPath().startsWith(inside)) throw new IOException("Unexpected file in the download.");
                out.getParentFile().mkdirs();
                try (InputStream in = zip.getInputStream(entry); OutputStream to = new FileOutputStream(out)) {
                    byte[] buffer = new byte[128 * 1024];
                    int n;
                    while ((n = in.read(buffer)) != -1) {
                        to.write(buffer, 0, n);
                        counter.add(n);
                    }
                }
            }

            try (InputStream in = zip.getInputStream(linux)) {
                // Unpacked straight from the APK, so there is never a second copy of it on disk.
                InputStream counted = new java.io.FilterInputStream(new BufferedInputStream(in, 256 * 1024)) {
                    @Override public int read(byte[] b, int off, int len) throws IOException {
                        int n = super.read(b, off, len);
                        if (n > 0) counter.add(n);
                        return n;
                    }
                };
                if (!TarCompressorUtils.extract(TarCompressorUtils.Type.ZSTD, counted, root, null))
                    throw new IOException("Couldn’t unpack the engine. Is there enough free space?");
            }
        }

        rootFS.createRFSVersionFile(ROOTFS_VERSION);
        ContainerManager manager = new ContainerManager(context);
        for (Container container : manager.getContainers()) {
            container.putExtra("rfsVersion", null);
            container.saveData();
        }
        if (find(manager, SHARED) == null && create(manager, SHARED) == null)
            throw new IOException("Couldn’t set Windows up. Is there enough free space?");
        // The time tells the game's process that what it remembers about the old files is out of date.
        FileUtils.writeString(version, VERSION+" "+System.currentTimeMillis());
    }

    /** Deletes the engine, every Windows folder and everything in them. */
    public static void remove(Context context) {
        stop(context);
        FileUtils.delete(RootFS.find(context).getRootDir());
        FileUtils.delete(dir(context));
        FileUtils.delete(new File(context.getFilesDir(), "pulseaudio"));
    }

    private static final class Counter {
        private final long total;
        private final Progress progress;
        private long done;
        private int last = -1;

        Counter(long total, Progress progress) {
            this.total = Math.max(1, total);
            this.progress = progress;
        }

        void add(long n) {
            done += n;
            int now = (int)(done * 200 / total);
            if (now == last) return;
            last = now;
            progress.at(Math.min(1.0, (double)done / total));
        }
    }

    // ------------------------------------------------------------ Windows folders

    private static Container find(ContainerManager manager, String name) {
        for (Container c : manager.getContainers()) if (c.getName().equals(name)) return c;
        return null;
    }

    private static Container create(ContainerManager manager, String name) {
        try {
            JSONObject data = new JSONObject();
            data.put("name", name);
            data.put("wincomponents", Container.DEFAULT_WINCOMPONENTS);
            return manager.createContainer(data);
        }
        catch (JSONException e) {
            return null;
        }
    }

    private static final Pattern IN_CONTAINER = Pattern.compile("/home/"+RootFS.USER+"-([0-9]+)/\\.wine/drive_c(/.*)$");

    /** Deletes the Windows folder a game had to itself, with the saves in it. */
    public static void forget(Context context, String id) {
        ContainerManager manager = new ContainerManager(context);
        Container own = find(manager, "game "+id);
        if (own != null) FileUtils.delete(own.getRootDir());
    }

    /** The C: drives there are, so Ink can look for what an installer added. */
    public static List<String> drives(Context context) {
        List<String> out = new ArrayList<>();
        for (Container c : new ContainerManager(context).getContainers()) out.add(new File(c.getRootDir(), ".wine/drive_c").getPath());
        return out;
    }

    // ------------------------------------------------------------ starting a game

    /** Letter and folder of every drive a game sees besides C: and Z:. */
    private static List<String[]> letters(Context context) {
        List<String[]> out = new ArrayList<>();
        out.add(new String[]{"D", Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS).getPath()});
        out.add(new String[]{"E", Environment.getExternalStorageDirectory().getPath()});
        out.add(new String[]{"G", gamesDir(context).getPath()});
        char next = 'H';
        if (Build.VERSION.SDK_INT >= 30) {
            for (StorageVolume v : context.getSystemService(StorageManager.class).getStorageVolumes()) {
                File card = v.getDirectory();
                if (card != null && v.isRemovable() && !v.isPrimary() && next <= 'K') out.add(new String[]{String.valueOf(next++), card.getPath()});
            }
        }
        return out;
    }

    /** "/storage/emulated/0/Games/a.exe" as Windows sees it. Null when no drive holds it. */
    static String dosPath(String path, List<String[]> letters) {
        Matcher c = IN_CONTAINER.matcher(path);
        if (c.find()) return "C:"+c.group(2).replace('/', '\\');
        String[] best = null;
        for (String[] d : letters) if (path.startsWith(d[1]+"/") && (best == null || d[1].length() > best[1].length())) best = d;
        return best == null ? null : best[0]+":"+path.substring(best[1].length()).replace('/', '\\');
    }

    /** Puts a game's settings in place and says how to open it. */
    public static Intent prepare(Context context, JSONObject game) throws IOException, JSONException {
        if (!installed(context)) throw new IOException("PC games aren’t set up yet.");
        String exe = game.getString("exe");
        if (!new File(exe).isFile()) throw new IOException("Ink can’t find "+new File(exe).getName()+" any more. Was it moved or deleted?");
        String id = game.getString("id");
        // One game at a time: they'd share a screen, sound and memory.
        if (gameProcess(context) != 0) {
            stop(context);
            for (int i = 0; i < 30 && gameProcess(context) != 0; i++) android.os.SystemClock.sleep(100);
        }

        ContainerManager manager = new ContainerManager(context);
        Matcher installedIn = IN_CONTAINER.matcher(exe);
        Container container;
        if (installedIn.find()) {
            container = manager.getContainerById(Integer.parseInt(installedIn.group(1)));
        }
        else {
            String name = game.optBoolean("own") ? "game "+id : SHARED;
            container = find(manager, name);
            if (container == null) container = create(manager, name);
        }
        if (container == null) throw new IOException("Couldn’t open the Windows folder for this game. Is there enough free space?");

        List<String[]> letters = letters(context);
        String path = dosPath(exe, letters);
        if (path == null) throw new IOException("Ink can’t start games from that folder. Copy the game into Ink instead.");
        String args = game.optString("args");
        if (exe.toLowerCase(java.util.Locale.ROOT).endsWith(".msi")) {
            // Not a program itself: Windows' installer opens it.
            args = "/i \""+path+"\" "+args;
            path = "C:\\windows\\system32\\msiexec.exe";
        }
        StringBuilder drives = new StringBuilder();
        for (String[] d : letters) drives.append(d[0]).append(':').append(d[1]);
        container.setDrives(drives.toString());
        container.setHUDMode((byte)game.optInt("hud"));
        container.setStartupSelection(Container.STARTUP_SELECTION_ESSENTIAL);
        container.saveData();

        StringBuilder text = new StringBuilder("[Desktop Entry]\nType=Application\nName=game\n\n[Extra Data]\n");
        line(text, "path", path);
        line(text, "execArgs", args);
        line(text, "wincomponents", container.getWinComponents());
        for (String key : new String[]{"screenSize", "graphicsDriver", "graphicsDriverConfig", "dxwrapper", "dxwrapperConfig", "box64Preset", "audioDriver", "controlsProfile", "forceFullscreen"})
            line(text, key, game.optString(key));
        String env = game.optString("envVars");
        if (!env.contains("LC_ALL=") && looksJapanese(exe, new File(exe).getAbsoluteFile().getParentFile().list())) {
            useJapanese(context, container);
            env = "LC_ALL=ja_JP.UTF-8 "+env;
        }
        line(text, "envVars", (Container.DEFAULT_ENV_VARS+" "+env).trim());
        File desktop = new File(container.getUserDir(), "Desktop");
        desktop.mkdirs();
        File shortcut = new File(desktop, "ink-"+Integer.toHexString(id.hashCode())+".desktop");
        if (!FileUtils.writeString(shortcut, text.toString())) throw new IOException("Couldn’t save this game’s settings. Is there enough free space?");

        new File(dir(context), "last.json").delete();

        return new Intent(context, XServerDisplayActivity.class)
            .putExtra("container_id", container.id)
            .putExtra("shortcut_path", shortcut.getPath())
            .putExtra("game_id", id)
            .putExtra("log", game.optBoolean("log"))
            .putExtra("game_name", game.optString("name", "PC game"))
            .putExtra("accent", game.optInt("accent", 0xffff5a36));
    }

    private static final Pattern KANA = Pattern.compile("[\\u3041-\\u30fa\\uff66-\\uff9d]");

    /** Older Japanese games only start, or only show their text, on a Japanese Windows. */
    static boolean looksJapanese(String exe, String[] beside) {
        if (KANA.matcher(exe).find()) return true;
        if (beside != null) for (String name : beside) if (KANA.matcher(name).find()) return true;
        return false;
    }

    /** The engine knows English, Russian and Portuguese, and has no Japanese font. Android does. */
    private static void useJapanese(Context context, Container container) {
        File locales = new File(RootFS.find(context).getRootDir(), "usr/lib/locale");
        // What Windows takes from it is its name; the character set inside is UTF-8 in all of them.
        File japanese = new File(locales, "ja_JP.utf8");
        if (!japanese.exists()) FileUtils.symlink("en_US.utf8", japanese.getPath());

        File fonts = new File(container.getRootDir(), ".wine/drive_c/windows/Fonts");
        fonts.mkdirs();
        for (String name : new String[]{"NotoSansCJK-Regular.ttc", "NotoSerifCJK-Regular.ttc"}) {
            File theirs = new File("/system/fonts", name), ours = new File(fonts, name);
            if (theirs.isFile() && !ours.exists()) FileUtils.symlink(theirs.getPath(), ours.getPath());
        }
    }

    /** Brings the game that's open back to the front. */
    public static Intent reopen(Context context) {
        return new Intent(context, XServerDisplayActivity.class);
    }

    /** One setting. Line breaks would start another, so they become spaces. */
    private static void line(StringBuilder out, String key, String value) {
        if (value != null && !value.isEmpty()) out.append(key).append('=').append(value.replaceAll("[\\r\\n]+", " ").trim()).append('\n');
    }

    // ------------------------------------------------------------ what's running

    /** The game that's open, or null. */
    public static String running(Context context) {
        if (gameProcess(context) == 0) return null;
        String id = FileUtils.readString(new File(dir(context), "running")).trim();
        return id.isEmpty() ? null : id;
    }

    static void setRunning(Context context, String id) {
        File f = new File(dir(context), "running");
        if (id == null) f.delete();
        else FileUtils.writeString(f, id);
    }

    private static int gameProcess(Context context) {
        List<ActivityManager.RunningAppProcessInfo> all = context.getSystemService(ActivityManager.class).getRunningAppProcesses();
        for (ActivityManager.RunningAppProcessInfo p : all != null ? all : Collections.<ActivityManager.RunningAppProcessInfo>emptyList())
            if (p.processName.equals(context.getPackageName()+":pc")) return p.pid;
        return 0;
    }

    /** Ends the game that's open, if there is one. For use from Ink's main process. */
    public static void stop(Context context) {
        int pid = gameProcess(context);
        if (pid != 0 && pid != Process.myPid()) Process.killProcess(pid);
        killPrograms();
        setRunning(context, null);
    }

    /**
     * Ends every Windows and Linux program of the engine's. They aren't Android processes, so
     * they'd outlive the game's screen. All of them run as one of these two files.
     */
    static void killPrograms() {
        String[] pids = new File("/proc").list();
        if (pids == null) return;
        for (String name : pids) {
            if (!Character.isDigit(name.charAt(0))) continue;
            try {
                String exe = Os.readlink("/proc/"+name+"/exe");
                if (exe.endsWith("/libinkld.so") || exe.endsWith("/libpulseaudio.so")) Process.sendSignal(Integer.parseInt(name), OsConstants.SIGKILL);
            }
            catch (Exception e) {
                // Another app's process, or it just ended.
            }
        }
    }

    /** What happened the last time a game was open, once. */
    public static String takeLast(Context context) {
        File f = new File(dir(context), "last.json");
        if (!f.isFile()) return null;
        String text = FileUtils.readString(f);
        f.delete();
        return text;
    }
}
