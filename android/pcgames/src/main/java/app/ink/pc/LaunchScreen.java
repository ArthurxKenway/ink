package app.ink.pc;

import android.content.Context;
import android.content.res.ColorStateList;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;

/** Covers the screen until the game shows its first window. */
public final class LaunchScreen extends FrameLayout {
    private static final long SLOW = 45_000;
    private final TextView status;
    private final TextView hint;
    private final Runnable slow;

    public LaunchScreen(Context c, String name, int accent, Runnable cancel) {
        super(c);
        setBackgroundColor(Ui.BACK);
        setClickable(true);

        LinearLayout column = new LinearLayout(c);
        column.setOrientation(LinearLayout.VERTICAL);
        column.setGravity(Gravity.CENTER_HORIZONTAL);

        TextView title = Ui.text(c, name, 26, Ui.TEXT, true);
        title.setGravity(Gravity.CENTER);
        title.setMaxLines(2);
        column.addView(title, wrap(c, 0));

        ProgressBar bar = new ProgressBar(c, null, android.R.attr.progressBarStyleHorizontal);
        bar.setIndeterminate(true);
        bar.setIndeterminateTintList(ColorStateList.valueOf(accent));
        LinearLayout.LayoutParams wide = new LinearLayout.LayoutParams(Ui.dp(c, 260), ViewGroup.LayoutParams.WRAP_CONTENT);
        wide.topMargin = Ui.dp(c, 22);
        column.addView(bar, wide);

        status = Ui.text(c, "Getting Windows ready…", 14, Ui.QUIET, false);
        column.addView(status, wrap(c, 12));

        hint = Ui.text(c, "Still going. The first start of a game takes the longest, because its code is translated for your phone.", 13, Ui.QUIET, false);
        hint.setGravity(Gravity.CENTER);
        hint.setMaxWidth(Ui.dp(c, 420));
        hint.setVisibility(View.GONE);
        column.addView(hint, wrap(c, 12));

        TextView stop = Ui.text(c, "Cancel", 15, Ui.TEXT, true);
        stop.setPadding(Ui.dp(c, 26), Ui.dp(c, 12), Ui.dp(c, 26), Ui.dp(c, 12));
        Ui.plate(stop, Ui.PLATE, accent);
        stop.setOnClickListener((v) -> cancel.run());
        column.addView(stop, wrap(c, 26));

        LayoutParams center = new LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER);
        center.leftMargin = center.rightMargin = Ui.dp(c, 32);
        addView(column, center);

        slow = () -> hint.setVisibility(View.VISIBLE);
        postDelayed(slow, SLOW);
    }

    private static LinearLayout.LayoutParams wrap(Context c, int top) {
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        p.topMargin = Ui.dp(c, top);
        return p;
    }

    /** Safe from any thread. */
    public void say(String text) {
        post(() -> status.setText(text));
    }

    /** The game is on screen. Safe from any thread. */
    public void done() {
        post(() -> {
            removeCallbacks(slow);
            animate().alpha(0).setDuration(250).withEndAction(() -> {
                ViewGroup parent = (ViewGroup)getParent();
                if (parent != null) parent.removeView(this);
            });
        });
    }
}
