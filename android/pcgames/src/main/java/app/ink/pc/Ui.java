package app.ink.pc;

import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.graphics.drawable.StateListDrawable;
import android.util.TypedValue;
import android.view.View;
import android.widget.TextView;

/** The few looks the game's menu and loading screen share. */
final class Ui {
    static final int BACK = 0xff0f1115;
    static final int PLATE = 0xff1b1f27;
    static final int TEXT = 0xfff2f3f5;
    static final int QUIET = 0xff9aa1ad;
    static final int DANGER = 0xffff6b5e;

    private Ui() {}

    static int dp(Context c, float v) {
        return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, c.getResources().getDisplayMetrics()));
    }

    static TextView text(Context c, String s, float size, int color, boolean bold) {
        TextView t = new TextView(c);
        t.setText(s);
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, size);
        t.setTextColor(color);
        if (bold) t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        return t;
    }

    private static GradientDrawable plate(Context c, int fill, int ring) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(fill);
        d.setCornerRadius(dp(c, 10));
        if (ring != 0) d.setStroke(dp(c, 2), ring);
        return d;
    }

    /** A plate that answers to touch, and shows a ring when a controller is on it. */
    static void plate(View v, int fill, int accent) {
        Context c = v.getContext();
        StateListDrawable d = new StateListDrawable();
        d.addState(new int[]{android.R.attr.state_focused}, plate(c, fill, accent));
        d.addState(new int[0], plate(c, fill, 0));
        Drawable mask = plate(c, 0xffffffff, 0);
        v.setBackground(new RippleDrawable(ColorStateList.valueOf(0x33ffffff), d, mask));
        v.setClickable(true);
        v.setFocusable(true);
    }

    /** Black or white, whichever reads better on [color]. */
    static int on(int color) {
        double light = .299 * (color >> 16 & 255) + .587 * (color >> 8 & 255) + .114 * (color & 255);
        return light > 150 ? 0xff101114 : 0xffffffff;
    }
}
