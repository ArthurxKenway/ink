package androidx.preference;

import android.content.Context;
import android.util.AttributeSet;

public class TwoStatePreference extends Preference {
    private boolean checked;
    private boolean checkedSet;
    private CharSequence summaryOn;
    private CharSequence summaryOff;

    public TwoStatePreference(Context context) { super(context); }
    public TwoStatePreference(Context context, AttributeSet attrs) { super(context, attrs); }

    public boolean isChecked() {
        if (checkedSet) return checked;
        Object d = getDefaultValue();
        return getPersistedBoolean(d instanceof Boolean ? (Boolean) d : false);
    }

    public void setChecked(boolean checked) {
        this.checked = checked;
        this.checkedSet = true;
        persistBoolean(checked);
    }

    public CharSequence getSummaryOn() { return summaryOn; }
    public void setSummaryOn(CharSequence summary) { this.summaryOn = summary; }
    public CharSequence getSummaryOff() { return summaryOff; }
    public void setSummaryOff(CharSequence summary) { this.summaryOff = summary; }
    public boolean getDisableDependentsState() { return false; }
    public void setDisableDependentsState(boolean disableDependentsState) {}

    @Override
    public CharSequence getSummary() {
        boolean on = isChecked();
        if (on && summaryOn != null) return summaryOn;
        if (!on && summaryOff != null) return summaryOff;
        return super.getSummary();
    }
}
