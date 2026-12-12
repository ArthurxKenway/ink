package androidx.preference;

import android.content.Context;
import android.content.SharedPreferences;
import android.util.AttributeSet;

import java.util.Set;

/**
 * Headless androidx.preference.Preference: holds what an extension sets up in
 * setupPreferenceScreen so the bridge can describe it to Ink and apply changes.
 * Values persist to the SharedPreferences of the screen the preference was added to.
 */
public class Preference {
    private Context context;
    private String key;
    private CharSequence title;
    private CharSequence summary;
    private Object defaultValue;
    private boolean enabled = true;
    private boolean visible = true;
    private boolean persistent = true;
    private int order = Integer.MAX_VALUE;
    private String dependency;
    private OnPreferenceChangeListener changeListener;
    private OnPreferenceClickListener clickListener;
    SharedPreferences sharedPreferences;

    public Preference() {}
    public Preference(Context context) { this.context = context; }
    public Preference(Context context, AttributeSet attrs) { this.context = context; }

    public Context getContext() { return context; }

    public String getKey() { return key; }
    public void setKey(String key) { this.key = key; }
    public boolean hasKey() { return key != null && !key.isEmpty(); }

    public CharSequence getTitle() { return title; }
    public void setTitle(CharSequence title) { this.title = title; }

    public CharSequence getSummary() { return summary; }
    public void setSummary(CharSequence summary) { this.summary = summary; }

    public void setDefaultValue(Object defaultValue) { this.defaultValue = defaultValue; }
    /** Not in androidx: lets the bridge report the default. */
    public Object getDefaultValue() { return defaultValue; }

    public boolean isEnabled() { return enabled; }
    public void setEnabled(boolean enabled) { this.enabled = enabled; }
    public boolean isVisible() { return visible; }
    public void setVisible(boolean visible) { this.visible = visible; }
    public boolean isPersistent() { return persistent; }
    public void setPersistent(boolean persistent) { this.persistent = persistent; }
    public boolean isSelectable() { return true; }
    public void setSelectable(boolean selectable) {}
    public void setIconSpaceReserved(boolean reserved) {}
    public void setSingleLineTitle(boolean singleLine) {}
    public void setShouldDisableView(boolean shouldDisableView) {}
    public int getOrder() { return order; }
    public void setOrder(int order) { this.order = order; }
    public String getDependency() { return dependency; }
    public void setDependency(String dependencyKey) { this.dependency = dependencyKey; }
    public void notifyChanged() {}

    public OnPreferenceChangeListener getOnPreferenceChangeListener() { return changeListener; }
    public void setOnPreferenceChangeListener(OnPreferenceChangeListener l) { this.changeListener = l; }
    public OnPreferenceClickListener getOnPreferenceClickListener() { return clickListener; }
    public void setOnPreferenceClickListener(OnPreferenceClickListener l) { this.clickListener = l; }

    public boolean callChangeListener(Object newValue) {
        return changeListener == null || changeListener.onPreferenceChange(this, newValue);
    }

    public SharedPreferences getSharedPreferences() { return sharedPreferences; }

    protected boolean shouldPersist() { return persistent && hasKey() && sharedPreferences != null; }

    protected String getPersistedString(String def) { return shouldPersist() ? sharedPreferences.getString(key, def) : def; }
    protected boolean persistString(String v) { if (!shouldPersist()) return false; sharedPreferences.edit().putString(key, v).apply(); return true; }
    protected boolean getPersistedBoolean(boolean def) { return shouldPersist() ? sharedPreferences.getBoolean(key, def) : def; }
    protected boolean persistBoolean(boolean v) { if (!shouldPersist()) return false; sharedPreferences.edit().putBoolean(key, v).apply(); return true; }
    protected int getPersistedInt(int def) { return shouldPersist() ? sharedPreferences.getInt(key, def) : def; }
    protected boolean persistInt(int v) { if (!shouldPersist()) return false; sharedPreferences.edit().putInt(key, v).apply(); return true; }
    public Set<String> getPersistedStringSet(Set<String> def) { return shouldPersist() ? sharedPreferences.getStringSet(key, def) : def; }
    public boolean persistStringSet(Set<String> v) { if (!shouldPersist()) return false; sharedPreferences.edit().putStringSet(key, v).apply(); return true; }

    @Override public String toString() { return getClass().getSimpleName() + "(" + key + ")"; }

    public interface OnPreferenceChangeListener {
        boolean onPreferenceChange(Preference preference, Object newValue);
    }

    public interface OnPreferenceClickListener {
        boolean onPreferenceClick(Preference preference);
    }
}
