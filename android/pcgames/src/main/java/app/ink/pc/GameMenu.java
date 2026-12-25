package app.ink.pc;

import android.content.Context;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import com.winlator.R;

import java.util.List;

/** The panel that slides in over a running game. Works by touch and with a controller. */
public final class GameMenu extends ScrollView {
    /** What the menu shows and does. The game's screen answers it. */
    public interface Host {
        /** Names of the button layouts, the first one being "Off". */
        List<String> layouts();
        int layout();
        void setLayout(int index);
        void editLayout();
        boolean mouseLook();
        void setMouseLook(boolean on);
        boolean stretched();
        void toggleStretched();
        int hud();
        void setHud(int mode);
        boolean hasLog();
        void open(int what);
        void resume();
        void quit();
    }

    public static final int KEYBOARD = 0, EFFECTS = 1, TASKS = 2, MAGNIFIER = 3, PICTURE_IN_PICTURE = 4, GESTURES = 5, LOG = 6;

    private final Host host;
    private final String name;
    private final int accent;
    private final LinearLayout column;
    private boolean sure;

    public GameMenu(Context c, String name, int accent, Host host) {
        super(c);
        this.host = host;
        this.name = name;
        this.accent = accent;
        setBackgroundColor(0xf50f1115);
        setClickable(true);
        setVerticalScrollBarEnabled(false);
        column = new LinearLayout(c);
        column.setOrientation(LinearLayout.VERTICAL);
        int side = Ui.dp(c, 18);
        column.setPadding(side, side, side, side);
        addView(column, new LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
    }

    /** Draws the menu again with things as they are now. */
    public void refresh(boolean opened) {
        if (opened) sure = false;
        Context c = getContext();
        column.removeAllViews();

        TextView title = Ui.text(c, name, 19, Ui.TEXT, true);
        title.setMaxLines(2);
        add(title, 0);

        View resume = row("Back to the game", 0, () -> host.resume());
        add(resume, 14);

        heading("Buttons on screen");
        chips(host.layouts(), host.layout(), (i) -> {
            host.setLayout(i);
            refresh(false);
        });
        if (host.layout() > 0) add(row("Move or change the buttons", R.drawable.icon_edit, () -> host.editLayout()), 8);
        add(toggle("Mouse look", "For games that turn the camera with the mouse", host.mouseLook(), () -> host.setMouseLook(!host.mouseLook())), 8);
        add(row("Keyboard", R.drawable.icon_keyboard, () -> host.open(KEYBOARD)), 8);

        heading("Picture");
        chips(java.util.Arrays.asList("No counter", "Frame rate", "Full"), host.hud(), (i) -> {
            host.setHud(i);
            refresh(false);
        });
        add(toggle("Fill the screen", "Stretches the picture to the edges", host.stretched(), host::toggleStretched), 8);
        add(row("Colours and sharpening", R.drawable.icon_screen_effect, () -> host.open(EFFECTS)), 8);
        add(row("Magnifier", R.drawable.icon_magnifier, () -> host.open(MAGNIFIER)), 8);
        add(row("Small window", R.drawable.icon_pip_mode, () -> host.open(PICTURE_IN_PICTURE)), 8);

        heading("Windows");
        add(row("Open programs", R.drawable.icon_task_manager, () -> host.open(TASKS)), 0);
        add(row("Touch gestures", R.drawable.icon_help, () -> host.open(GESTURES)), 8);
        if (host.hasLog()) add(row("Log", R.drawable.icon_debug, () -> host.open(LOG)), 8);

        TextView quit = Ui.text(c, sure ? "Tap again to close. Unsaved progress is lost." : "Close the game", 15, Ui.DANGER, true);
        quit.setGravity(Gravity.CENTER);
        quit.setPadding(Ui.dp(c, 14), Ui.dp(c, 14), Ui.dp(c, 14), Ui.dp(c, 14));
        Ui.plate(quit, 0xff2a1917, Ui.DANGER);
        quit.setOnClickListener((v) -> {
            if (sure) {
                host.quit();
                return;
            }
            sure = true;
            quit.setText("Tap again to close. Unsaved progress is lost.");
        });
        add(quit, 24);
        if (opened) {
            scrollTo(0, 0);
            resume.requestFocus();
        }
    }

    private void add(View v, int top) {
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        p.topMargin = Ui.dp(getContext(), top);
        column.addView(v, p);
    }

    private void heading(String s) {
        add(Ui.text(getContext(), s, 13, Ui.QUIET, true), 22);
        View gap = new View(getContext());
        column.addView(gap, new LinearLayout.LayoutParams(1, Ui.dp(getContext(), 8)));
    }

    private View row(String label, int icon, Runnable tap) {
        Context c = getContext();
        LinearLayout r = new LinearLayout(c);
        r.setGravity(Gravity.CENTER_VERTICAL);
        r.setMinimumHeight(Ui.dp(c, 48));
        r.setPadding(Ui.dp(c, 14), Ui.dp(c, 8), Ui.dp(c, 14), Ui.dp(c, 8));
        boolean main = icon == 0;
        if (!main) {
            ImageView i = new ImageView(c);
            i.setImageResource(icon);
            i.setColorFilter(Ui.QUIET);
            LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(Ui.dp(c, 22), Ui.dp(c, 22));
            p.rightMargin = Ui.dp(c, 12);
            r.addView(i, p);
        }
        r.addView(Ui.text(c, label, 15, main ? Ui.on(accent) : Ui.TEXT, main));
        if (main) r.setGravity(Gravity.CENTER);
        Ui.plate(r, main ? accent : Ui.PLATE, main ? 0xffffffff : accent);
        r.setOnClickListener((v) -> tap.run());
        return r;
    }

    private View toggle(String label, String about, boolean on, Runnable tap) {
        Context c = getContext();
        LinearLayout r = new LinearLayout(c);
        r.setGravity(Gravity.CENTER_VERTICAL);
        r.setPadding(Ui.dp(c, 14), Ui.dp(c, 10), Ui.dp(c, 14), Ui.dp(c, 10));
        LinearLayout words = new LinearLayout(c);
        words.setOrientation(LinearLayout.VERTICAL);
        words.addView(Ui.text(c, label, 15, Ui.TEXT, false));
        words.addView(Ui.text(c, about, 12, Ui.QUIET, false));
        r.addView(words, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        TextView state = Ui.text(c, on ? "On" : "Off", 14, on ? Ui.TEXT : Ui.QUIET, true);
        state.setPadding(Ui.dp(c, 12), 0, 0, 0);
        r.addView(state);
        Ui.plate(r, on ? 0xff2a3040 : Ui.PLATE, accent);
        r.setContentDescription(label+", "+(on ? "on" : "off"));
        r.setOnClickListener((v) -> {
            tap.run();
            refresh(false);
        });
        return r;
    }

    private interface Pick {
        void at(int index);
    }

    private void chips(List<String> names, int selected, Pick pick) {
        Context c = getContext();
        HorizontalScrollView scroll = new HorizontalScrollView(c);
        scroll.setHorizontalScrollBarEnabled(false);
        scroll.setFocusable(false);
        LinearLayout r = new LinearLayout(c);
        for (int i = 0; i < names.size(); i++) {
            boolean on = i == selected;
            TextView t = Ui.text(c, names.get(i), 14, on ? Ui.on(accent) : Ui.TEXT, on);
            t.setPadding(Ui.dp(c, 14), Ui.dp(c, 11), Ui.dp(c, 14), Ui.dp(c, 11));
            Ui.plate(t, on ? accent : Ui.PLATE, on ? 0xffffffff : accent);
            t.setSelected(on);
            final int index = i;
            t.setOnClickListener((v) -> pick.at(index));
            LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            p.rightMargin = Ui.dp(c, 8);
            r.addView(t, p);
        }
        scroll.addView(r);
        add(scroll, 0);
    }
}
