package android.widget;

import android.content.Context;
import android.text.TextWatcher;
import android.view.View;

public class TextView extends View {
    private CharSequence text = "";
    private int inputType;

    public TextView() {}
    public TextView(Context context) {}

    public CharSequence getText() { return text; }
    public void setText(CharSequence text) { this.text = text; }
    public void setInputType(int type) { this.inputType = type; }
    public int getInputType() { return inputType; }
    public void setHint(CharSequence hint) {}
    public void setError(CharSequence error) {}
    public void setSingleLine() {}
    public void setSingleLine(boolean singleLine) {}
    public void setMaxLines(int maxLines) {}
    public void addTextChangedListener(TextWatcher watcher) {}
    public void removeTextChangedListener(TextWatcher watcher) {}
}
