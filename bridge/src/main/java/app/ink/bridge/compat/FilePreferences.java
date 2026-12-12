package app.ink.bridge.compat;

import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * SharedPreferences backed by one JSON file. Values keep their type:
 * {"key": {"t": "s|i|l|f|b|set", "v": value}}.
 */
public final class FilePreferences implements SharedPreferences {
    private final File file;
    private final Map<String, Object> values = new HashMap<>();
    private final List<OnSharedPreferenceChangeListener> listeners = new CopyOnWriteArrayList<>();

    public FilePreferences(File file) {
        this.file = file;
        load();
    }

    private void load() {
        if (!file.isFile()) return;
        try {
            JSONObject root = new JSONObject(new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8));
            for (String key : root.keySet()) {
                JSONObject e = root.optJSONObject(key);
                if (e == null) continue;
                String t = e.optString("t");
                switch (t) {
                    case "s": values.put(key, e.optString("v")); break;
                    case "i": values.put(key, e.optInt("v")); break;
                    case "l": values.put(key, e.optLong("v")); break;
                    case "f": values.put(key, (float) e.optDouble("v")); break;
                    case "b": values.put(key, e.optBoolean("v")); break;
                    case "set": {
                        Set<String> set = new LinkedHashSet<>();
                        JSONArray a = e.optJSONArray("v");
                        if (a != null) for (int i = 0; i < a.length(); i++) set.add(a.optString(i));
                        values.put(key, set);
                        break;
                    }
                    default: break;
                }
            }
        } catch (Exception ex) {
            System.err.println("[ink-bridge] could not read " + file + ": " + ex);
        }
    }

    private synchronized void save() {
        JSONObject root = new JSONObject();
        for (Map.Entry<String, Object> en : values.entrySet()) {
            Object v = en.getValue();
            JSONObject e = new JSONObject();
            if (v instanceof String) e.put("t", "s").put("v", v);
            else if (v instanceof Integer) e.put("t", "i").put("v", v);
            else if (v instanceof Long) e.put("t", "l").put("v", v);
            else if (v instanceof Float) e.put("t", "f").put("v", ((Float) v).doubleValue());
            else if (v instanceof Boolean) e.put("t", "b").put("v", v);
            else if (v instanceof Set) e.put("t", "set").put("v", new JSONArray((Set<?>) v));
            else continue;
            root.put(en.getKey(), e);
        }
        try {
            File parent = file.getParentFile();
            if (parent != null) //noinspection ResultOfMethodCallIgnored
                parent.mkdirs();
            File tmp = new File(file.getPath() + ".tmp");
            Files.write(tmp.toPath(), root.toString(2).getBytes(StandardCharsets.UTF_8));
            Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
        } catch (IOException ex) {
            System.err.println("[ink-bridge] could not write " + file + ": " + ex);
        }
    }

    @Override public synchronized Map<String, ?> getAll() { return new HashMap<>(values); }

    @Override public synchronized String getString(String key, String defValue) {
        Object v = values.get(key);
        return v == null ? defValue : v instanceof Set ? defValue : String.valueOf(v);
    }

    @SuppressWarnings("unchecked")
    @Override public synchronized Set<String> getStringSet(String key, Set<String> defValues) {
        Object v = values.get(key);
        return v instanceof Set ? new LinkedHashSet<>((Set<String>) v) : defValues;
    }

    @Override public synchronized int getInt(String key, int defValue) {
        Object v = values.get(key);
        if (v instanceof Number) return ((Number) v).intValue();
        if (v instanceof String) try { return Integer.parseInt((String) v); } catch (NumberFormatException ignored) {}
        return defValue;
    }

    @Override public synchronized long getLong(String key, long defValue) {
        Object v = values.get(key);
        if (v instanceof Number) return ((Number) v).longValue();
        if (v instanceof String) try { return Long.parseLong((String) v); } catch (NumberFormatException ignored) {}
        return defValue;
    }

    @Override public synchronized float getFloat(String key, float defValue) {
        Object v = values.get(key);
        if (v instanceof Number) return ((Number) v).floatValue();
        if (v instanceof String) try { return Float.parseFloat((String) v); } catch (NumberFormatException ignored) {}
        return defValue;
    }

    @Override public synchronized boolean getBoolean(String key, boolean defValue) {
        Object v = values.get(key);
        if (v instanceof Boolean) return (Boolean) v;
        if (v instanceof String) return Boolean.parseBoolean((String) v);
        return defValue;
    }

    @Override public synchronized boolean contains(String key) { return values.containsKey(key); }

    @Override public Editor edit() { return new EditorImpl(); }

    @Override public void registerOnSharedPreferenceChangeListener(OnSharedPreferenceChangeListener l) { listeners.add(l); }

    @Override public void unregisterOnSharedPreferenceChangeListener(OnSharedPreferenceChangeListener l) { listeners.remove(l); }

    private final class EditorImpl implements Editor {
        private final Map<String, Object> pending = new HashMap<>();
        private final Set<String> removed = new HashSet<>();
        private boolean clear;

        @Override public Editor putString(String key, String value) { return put(key, value); }
        @Override public Editor putStringSet(String key, Set<String> values) { return put(key, values == null ? null : new LinkedHashSet<>(values)); }
        @Override public Editor putInt(String key, int value) { return put(key, value); }
        @Override public Editor putLong(String key, long value) { return put(key, value); }
        @Override public Editor putFloat(String key, float value) { return put(key, value); }
        @Override public Editor putBoolean(String key, boolean value) { return put(key, value); }

        private synchronized Editor put(String key, Object value) {
            if (value == null) { removed.add(key); pending.remove(key); }
            else { pending.put(key, value); removed.remove(key); }
            return this;
        }

        @Override public synchronized Editor remove(String key) { removed.add(key); pending.remove(key); return this; }
        @Override public synchronized Editor clear() { clear = true; return this; }

        @Override public boolean commit() {
            List<String> changed = new ArrayList<>();
            synchronized (FilePreferences.this) {
                if (clear) { changed.addAll(values.keySet()); values.clear(); }
                for (String k : removed) if (values.remove(k) != null) changed.add(k);
                for (Map.Entry<String, Object> e : pending.entrySet()) {
                    values.put(e.getKey(), e.getValue());
                    changed.add(e.getKey());
                }
                save();
            }
            for (String k : changed) for (OnSharedPreferenceChangeListener l : listeners) {
                try { l.onSharedPreferenceChanged(FilePreferences.this, k); } catch (Throwable ignored) {}
            }
            return true;
        }

        @Override public void apply() { commit(); }
    }
}
