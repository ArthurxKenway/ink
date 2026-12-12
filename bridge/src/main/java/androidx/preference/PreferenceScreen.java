package androidx.preference;

import android.content.Context;
import android.content.SharedPreferences;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/**
 * Collects the preferences an extension adds. In androidx this extends PreferenceGroup;
 * extensions only call addPreference/getContext/findPreference on it.
 */
public class PreferenceScreen extends Preference {
    private final List<Preference> preferences = new ArrayList<>();
    private final SharedPreferences store;

    /** Bridge constructor: preferences added here persist into {@code store}. */
    public PreferenceScreen(Context context, SharedPreferences store) {
        super(context);
        this.store = store;
    }

    public boolean addPreference(Preference preference) {
        if (preference instanceof PreferenceScreen) return false;
        preference.sharedPreferences = store;
        preferences.add(preference);
        return true;
    }

    public boolean removePreference(Preference preference) { return preferences.remove(preference); }
    public void removeAll() { preferences.clear(); }
    public int getPreferenceCount() { return preferences.size(); }
    public Preference getPreference(int index) { return preferences.get(index); }

    @SuppressWarnings("unchecked")
    public <T extends Preference> T findPreference(CharSequence key) {
        if (key == null) return null;
        for (Preference p : preferences) if (key.toString().equals(p.getKey())) return (T) p;
        return null;
    }

    public List<Preference> getPreferences() { return Collections.unmodifiableList(preferences); }

    @Override public SharedPreferences getSharedPreferences() { return store; }
}
