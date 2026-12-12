package androidx.preference;

import android.content.Context;
import android.util.AttributeSet;

import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.Set;

public class MultiSelectListPreference extends DialogPreference {
    private CharSequence[] entries;
    private CharSequence[] entryValues;
    private Set<String> values;

    public MultiSelectListPreference(Context context) { super(context); }
    public MultiSelectListPreference(Context context, AttributeSet attrs) { super(context, attrs); }

    public CharSequence[] getEntries() { return entries; }
    public void setEntries(CharSequence[] entries) { this.entries = entries; }
    public CharSequence[] getEntryValues() { return entryValues; }
    public void setEntryValues(CharSequence[] entryValues) { this.entryValues = entryValues; }

    @SuppressWarnings("unchecked")
    public Set<String> getValues() {
        if (values != null) return values;
        Object d = getDefaultValue();
        Set<String> def = d instanceof Set ? (Set<String>) d : Collections.<String>emptySet();
        Set<String> v = getPersistedStringSet(def);
        return v == null ? Collections.<String>emptySet() : v;
    }

    public void setValues(Set<String> values) {
        this.values = values == null ? Collections.<String>emptySet() : new LinkedHashSet<>(values);
        persistStringSet(this.values);
    }

    public int findIndexOfValue(String value) {
        if (value != null && entryValues != null) {
            for (int i = entryValues.length - 1; i >= 0; i--) {
                if (entryValues[i] != null && entryValues[i].toString().equals(value)) return i;
            }
        }
        return -1;
    }
}
