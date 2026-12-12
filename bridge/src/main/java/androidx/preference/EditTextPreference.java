package androidx.preference;

import android.content.Context;
import android.util.AttributeSet;
import android.widget.EditText;

public class EditTextPreference extends DialogPreference {
    private String text;
    private boolean textSet;
    private OnBindEditTextListener onBindEditTextListener;

    public EditTextPreference(Context context) { super(context); }
    public EditTextPreference(Context context, AttributeSet attrs) { super(context, attrs); }

    public String getText() {
        if (textSet) return text;
        Object d = getDefaultValue();
        return getPersistedString(d == null ? null : d.toString());
    }

    public void setText(String text) {
        this.text = text;
        this.textSet = true;
        persistString(text);
    }

    public void setOnBindEditTextListener(OnBindEditTextListener listener) { this.onBindEditTextListener = listener; }
    public OnBindEditTextListener getOnBindEditTextListener() { return onBindEditTextListener; }

    public interface OnBindEditTextListener {
        void onBindEditText(EditText editText);
    }
}
