package android.view;

import android.content.Context;

/** Never rendered: exists so preference callbacks that mention views can be loaded. */
public class View {
    public View() {}
    public View(Context context) {}
    public Context getContext() { return app.ink.bridge.compat.AndroidHost.application(); }
    public void setEnabled(boolean enabled) {}
    public void setVisibility(int visibility) {}
}
