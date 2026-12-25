package app.ink.pc;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;

/**
 * The engine's Linux programs have Winlator's folder built into them. Ink's is one letter
 * shorter, so with a second slash (which Linux ignores) it fits exactly in its place, and
 * the files can be corrected while they are unpacked.
 */
public final class EnginePaths {
    static final String THEIRS = "/data/data/com.winlator/";
    static final String OURS = "/data/data/app.ink.ink//";
    private static final byte[] FROM = THEIRS.getBytes(StandardCharsets.US_ASCII);
    private static final byte[] TO = OURS.getBytes(StandardCharsets.US_ASCII);
    private static final int LAST = FROM.length - 1;
    private static final int[] SKIP = new int[256];

    static {
        java.util.Arrays.fill(SKIP, FROM.length);
        for (int i = 0; i < LAST; i++) SKIP[FROM[i] & 0xff] = LAST - i;
    }

    private EnginePaths() {}

    public static String correct(String path) {
        return path.replace(THEIRS, OURS);
    }

    /** Corrects every whole path in the first [length] bytes, and says how many there were. */
    static int correct(byte[] data, int length) {
        int found = 0;
        for (int i = 0; i + LAST < length; ) {
            byte last = data[i + LAST];
            if (last == FROM[LAST]) {
                int k = 0;
                while (k < LAST && data[i + k] == FROM[k]) k++;
                if (k == LAST) {
                    System.arraycopy(TO, 0, data, i, TO.length);
                    found++;
                    i += FROM.length;
                    continue;
                }
            }
            i += SKIP[last & 0xff];
        }
        return found;
    }

    /** Copies a file, correcting paths even where they fall across two reads. */
    public static void copy(InputStream in, OutputStream out) throws IOException {
        byte[] buffer = new byte[256 * 1024];
        int kept = 0;
        int read;
        while ((read = in.read(buffer, kept, buffer.length - kept)) != -1) {
            int have = kept + read;
            correct(buffer, have);
            kept = Math.min(LAST, have);
            out.write(buffer, 0, have - kept);
            System.arraycopy(buffer, have - kept, buffer, 0, kept);
        }
        out.write(buffer, 0, kept);
    }
}
