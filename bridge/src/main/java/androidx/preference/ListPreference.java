package androidx.preference;

import android.content.Context;
import android.util.AttributeSet;

public class ListPreference extends DialogPreference {
    private CharSequence[] entries;
    private CharSequence[] entryValues;
    private String value;
    private boolean valueSet;

    public ListPreference(Context context) { super(context); }
    public ListPreference(Context context, AttributeSet attrs) { super(context, attrs); }

    public CharSequence[] getEntries() { return entries; }
    public void setEntries(CharSequence[] entries) { this.entries = entries; }
    public CharSequence[] getEntryValues() { return entryValues; }
    public void setEntryValues(CharSequence[] entryValues) { this.entryValues = entryValues; }

    public String getValue() {
        if (valueSet) return value;
        Object d = getDefaultValue();
        return getPersistedString(d == null ? null : d.toString());
    }

    public void setValue(String value) {
        this.value = value;
        this.valueSet = true;
        persistString(value);
    }

    public void setValueIndex(int index) {
        if (entryValues != null && index >= 0 && index < entryValues.length) setValue(entryValues[index].toString());
    }

    public int findIndexOfValue(String value) {
        if (value != null && entryValues != null) {
            for (int i = entryValues.length - 1; i >= 0; i--) {
                if (entryValues[i] != null && entryValues[i].toString().equals(value)) return i;
            }
        }
        return -1;
    }

    public CharSequence getEntry() {
        int i = findIndexOfValue(getValue());
        return i >= 0 && entries != null && i < entries.length ? entries[i] : null;
    }

    @Override
    public CharSequence getSummary() {
        CharSequence s = super.getSummary();
        if (s == null) return null;
        String str = s.toString();
        if (!str.contains("%s")) return s;
        CharSequence entry = getEntry();
        try {
            return String.format(str, entry == null ? "" : entry);
        } catch (RuntimeException e) {
            return str;
        }
    }
}
