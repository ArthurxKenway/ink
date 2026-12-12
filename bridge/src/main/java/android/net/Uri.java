package android.net;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** RFC 3986 implementation of the android.net.Uri API used by extensions. */
public abstract class Uri implements Comparable<Uri> {
    private static final Pattern RFC3986 = Pattern.compile("^(([^:/?#]+):)?(//([^/?#]*))?([^?#]*)(\\?([^#]*))?(#(.*))?");
    private static final String DEFAULT_ALLOWED = "_-!.~'()*";

    public static final Uri EMPTY = new Impl(null, null, "", null, null);

    Uri() {}

    public abstract String getScheme();
    public abstract String getEncodedAuthority();
    public abstract String getEncodedPath();
    public abstract String getEncodedQuery();
    public abstract String getEncodedFragment();

    public static Uri parse(String s) {
        Matcher m = RFC3986.matcher(s);
        if (!m.matches()) return new Impl(null, null, s, null, null);
        return new Impl(m.group(2), m.group(4), m.group(5) == null ? "" : m.group(5), m.group(7), m.group(9));
    }

    public static Uri fromParts(String scheme, String ssp, String fragment) {
        return new Impl(scheme, null, encode(ssp, "/:@"), null, fragment == null ? null : encode(fragment));
    }

    public static Uri withAppendedPath(Uri base, String pathSegment) {
        return base.buildUpon().appendEncodedPath(pathSegment).build();
    }

    public String getAuthority() { return decode(getEncodedAuthority()); }
    public String getPath() { return decode(getEncodedPath()); }
    public String getQuery() { return decode(getEncodedQuery()); }
    public String getFragment() { return decode(getEncodedFragment()); }

    public String getUserInfo() {
        String a = getAuthority();
        if (a == null) return null;
        int at = a.lastIndexOf('@');
        return at < 0 ? null : a.substring(0, at);
    }

    public String getHost() {
        String a = getAuthority();
        if (a == null) return null;
        int at = a.lastIndexOf('@');
        String hp = at < 0 ? a : a.substring(at + 1);
        if (hp.startsWith("[")) {
            int end = hp.indexOf(']');
            return end < 0 ? hp : hp.substring(0, end + 1);
        }
        int colon = hp.lastIndexOf(':');
        return colon < 0 ? hp : hp.substring(0, colon);
    }

    public int getPort() {
        String a = getAuthority();
        if (a == null) return -1;
        int at = a.lastIndexOf('@');
        String hp = at < 0 ? a : a.substring(at + 1);
        int colon = hp.lastIndexOf(':');
        if (colon < 0 || hp.lastIndexOf(']') > colon) return -1;
        try { return Integer.parseInt(hp.substring(colon + 1)); } catch (NumberFormatException e) { return -1; }
    }

    public String getSchemeSpecificPart() {
        String s = toString();
        String scheme = getScheme();
        String rest = scheme == null ? s : s.substring(scheme.length() + 1);
        int hash = rest.indexOf('#');
        return decode(hash < 0 ? rest : rest.substring(0, hash));
    }

    public List<String> getPathSegments() {
        String p = getEncodedPath();
        if (p == null || p.isEmpty()) return Collections.emptyList();
        List<String> out = new ArrayList<>();
        for (String seg : p.split("/")) if (!seg.isEmpty()) out.add(decode(seg));
        return Collections.unmodifiableList(out);
    }

    public String getLastPathSegment() {
        List<String> segs = getPathSegments();
        return segs.isEmpty() ? null : segs.get(segs.size() - 1);
    }

    public boolean isHierarchical() { return getEncodedAuthority() != null || getEncodedPath().startsWith("/") || getScheme() == null; }
    public boolean isOpaque() { return !isHierarchical(); }
    public boolean isAbsolute() { return getScheme() != null; }
    public boolean isRelative() { return getScheme() == null; }

    private List<String[]> queryPairs() {
        String q = getEncodedQuery();
        List<String[]> out = new ArrayList<>();
        if (q == null || q.isEmpty()) return out;
        for (String part : q.split("&")) {
            int eq = part.indexOf('=');
            String k = eq < 0 ? part : part.substring(0, eq);
            String v = eq < 0 ? "" : part.substring(eq + 1);
            out.add(new String[]{decode(k.replace('+', ' ')), decode(v.replace('+', ' '))});
        }
        return out;
    }

    public String getQueryParameter(String key) {
        for (String[] kv : queryPairs()) if (kv[0].equals(key)) return kv[1];
        return null;
    }

    public List<String> getQueryParameters(String key) {
        List<String> out = new ArrayList<>();
        for (String[] kv : queryPairs()) if (kv[0].equals(key)) out.add(kv[1]);
        return Collections.unmodifiableList(out);
    }

    public Set<String> getQueryParameterNames() {
        Set<String> out = new LinkedHashSet<>();
        for (String[] kv : queryPairs()) out.add(kv[0]);
        return Collections.unmodifiableSet(out);
    }

    public boolean getBooleanQueryParameter(String key, boolean defaultValue) {
        String v = getQueryParameter(key);
        if (v == null) return defaultValue;
        v = v.toLowerCase();
        return !("false".equals(v) || "0".equals(v));
    }

    public Uri normalizeScheme() {
        String s = getScheme();
        if (s == null || s.equals(s.toLowerCase())) return this;
        return buildUpon().scheme(s.toLowerCase()).build();
    }

    public Builder buildUpon() {
        return new Builder().scheme(getScheme()).encodedAuthority(getEncodedAuthority()).encodedPath(getEncodedPath())
                .encodedQuery(getEncodedQuery()).encodedFragment(getEncodedFragment());
    }

    @Override public String toString() {
        StringBuilder sb = new StringBuilder();
        if (getScheme() != null) sb.append(getScheme()).append(':');
        if (getEncodedAuthority() != null) sb.append("//").append(getEncodedAuthority());
        sb.append(getEncodedPath());
        if (getEncodedQuery() != null) sb.append('?').append(getEncodedQuery());
        if (getEncodedFragment() != null) sb.append('#').append(getEncodedFragment());
        return sb.toString();
    }

    @Override public boolean equals(Object o) { return o instanceof Uri && toString().equals(o.toString()); }
    @Override public int hashCode() { return toString().hashCode(); }
    @Override public int compareTo(Uri other) { return toString().compareTo(other.toString()); }

    public static String encode(String s) { return encode(s, null); }

    public static String encode(String s, String allow) {
        if (s == null) return null;
        StringBuilder sb = new StringBuilder();
        for (byte b : s.getBytes(StandardCharsets.UTF_8)) {
            char c = (char) (b & 0xff);
            if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')
                    || DEFAULT_ALLOWED.indexOf(c) >= 0 || (allow != null && c < 0x80 && allow.indexOf(c) >= 0)) {
                sb.append(c);
            } else {
                sb.append('%').append(Character.toUpperCase(Character.forDigit((c >> 4) & 0xf, 16)))
                        .append(Character.toUpperCase(Character.forDigit(c & 0xf, 16)));
            }
        }
        return sb.toString();
    }

    public static String decode(String s) {
        if (s == null) return null;
        if (s.indexOf('%') < 0) return s;
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '%' && i + 2 < s.length()) {
                int hi = Character.digit(s.charAt(i + 1), 16), lo = Character.digit(s.charAt(i + 2), 16);
                if (hi >= 0 && lo >= 0) { out.write((hi << 4) | lo); i += 2; continue; }
            }
            byte[] bytes = String.valueOf(c).getBytes(StandardCharsets.UTF_8);
            out.write(bytes, 0, bytes.length);
        }
        return new String(out.toByteArray(), StandardCharsets.UTF_8);
    }

    private static final class Impl extends Uri {
        private final String scheme, authority, path, query, fragment;

        Impl(String scheme, String authority, String path, String query, String fragment) {
            this.scheme = scheme;
            this.authority = authority;
            this.path = path == null ? "" : path;
            this.query = query;
            this.fragment = fragment;
        }

        @Override public String getScheme() { return scheme; }
        @Override public String getEncodedAuthority() { return authority; }
        @Override public String getEncodedPath() { return path; }
        @Override public String getEncodedQuery() { return query; }
        @Override public String getEncodedFragment() { return fragment; }
    }

    public static final class Builder {
        private String scheme, authority, query, fragment;
        private String path = "";

        public Builder() {}

        public Builder scheme(String scheme) { this.scheme = scheme; return this; }
        public Builder authority(String authority) { this.authority = authority == null ? null : encode(authority, "@:[]"); return this; }
        public Builder encodedAuthority(String authority) { this.authority = authority; return this; }
        public Builder path(String path) { this.path = path == null ? "" : encode(path, "/"); return this; }
        public Builder encodedPath(String path) { this.path = path == null ? "" : path; return this; }
        public Builder appendPath(String segment) { return appendEncodedPath(encode(segment)); }

        public Builder appendEncodedPath(String segment) {
            if (segment == null || segment.isEmpty()) return this;
            if (path.isEmpty()) path = segment.startsWith("/") ? segment : "/" + segment;
            else if (path.endsWith("/")) path += segment.startsWith("/") ? segment.substring(1) : segment;
            else path += segment.startsWith("/") ? segment : "/" + segment;
            return this;
        }

        public Builder query(String query) { this.query = query == null ? null : encode(query, "=&"); return this; }
        public Builder encodedQuery(String query) { this.query = query; return this; }

        public Builder appendQueryParameter(String key, String value) {
            String pair = encode(key) + "=" + encode(value == null ? "" : value);
            query = (query == null || query.isEmpty()) ? pair : query + "&" + pair;
            return this;
        }

        public Builder clearQuery() { query = null; return this; }
        public Builder fragment(String fragment) { this.fragment = fragment == null ? null : encode(fragment); return this; }
        public Builder encodedFragment(String fragment) { this.fragment = fragment; return this; }

        public Builder opaquePart(String opaquePart) { this.authority = null; this.path = encode(opaquePart, "/:@"); return this; }
        public Builder encodedOpaquePart(String opaquePart) { this.authority = null; this.path = opaquePart; return this; }

        public Uri build() {
            String p = path;
            if (authority != null && !p.isEmpty() && !p.startsWith("/")) p = "/" + p;
            return new Impl(scheme, authority, p, query, fragment);
        }

        @Override public String toString() { return build().toString(); }
    }
}
