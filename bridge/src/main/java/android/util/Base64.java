package android.util;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;

/** android.util.Base64 with Android's flag semantics (DEFAULT wraps at 76 chars and ends with a newline). */
public final class Base64 {
    public static final int DEFAULT = 0;
    public static final int NO_PADDING = 1;
    public static final int NO_WRAP = 2;
    public static final int CRLF = 4;
    public static final int URL_SAFE = 8;
    public static final int NO_CLOSE = 16;

    private Base64() {}

    public static byte[] decode(String str, int flags) {
        return decode(str.getBytes(StandardCharsets.US_ASCII), flags);
    }

    public static byte[] decode(byte[] input, int flags) {
        return decode(input, 0, input.length, flags);
    }

    /** Lenient like Android: skips whitespace and other non-alphabet bytes, padding optional. */
    public static byte[] decode(byte[] input, int offset, int len, int flags) {
        StringBuilder sb = new StringBuilder(len);
        for (int i = offset; i < offset + len; i++) {
            char c = (char) (input[i] & 0xff);
            if (c == '=') break;
            if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) sb.append(c);
            else if (c == '+' || c == '-') sb.append('+');
            else if (c == '/' || c == '_') sb.append('/');
            else if (!Character.isWhitespace(c)) throw new IllegalArgumentException("bad base-64");
        }
        if (sb.length() % 4 == 1) throw new IllegalArgumentException("bad base-64");
        return java.util.Base64.getDecoder().decode(sb.toString());
    }

    public static String encodeToString(byte[] input, int flags) {
        return new String(encode(input, flags), StandardCharsets.US_ASCII);
    }

    public static String encodeToString(byte[] input, int offset, int len, int flags) {
        return new String(encode(input, offset, len, flags), StandardCharsets.US_ASCII);
    }

    public static byte[] encode(byte[] input, int flags) {
        return encode(input, 0, input.length, flags);
    }

    public static byte[] encode(byte[] input, int offset, int len, int flags) {
        byte[] slice = new byte[len];
        System.arraycopy(input, offset, slice, 0, len);
        java.util.Base64.Encoder enc = (flags & URL_SAFE) != 0 ? java.util.Base64.getUrlEncoder() : java.util.Base64.getEncoder();
        if ((flags & NO_PADDING) != 0) enc = enc.withoutPadding();
        byte[] raw = enc.encode(slice);
        if ((flags & NO_WRAP) != 0) return raw;
        byte[] nl = (flags & CRLF) != 0 ? new byte[]{'\r', '\n'} : new byte[]{'\n'};
        ByteArrayOutputStream out = new ByteArrayOutputStream(raw.length + raw.length / 76 * 2 + 2);
        for (int i = 0; i < raw.length; i += 76) {
            out.write(raw, i, Math.min(76, raw.length - i));
            out.write(nl, 0, nl.length);
        }
        return out.toByteArray();
    }
}
