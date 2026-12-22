package android.os;

import java.util.Arrays;
import java.util.Locale;
import java.util.stream.Collectors;

/** The person's languages, most wanted first; on the desktop, the one Java runs in. */
public final class LocaleList {
    private final Locale[] list;

    public LocaleList(Locale... list) { this.list = list.clone(); }

    public static LocaleList getDefault() { return new LocaleList(Locale.getDefault()); }
    public static LocaleList getAdjustedDefault() { return getDefault(); }
    public static LocaleList getEmptyLocaleList() { return new LocaleList(); }
    public static LocaleList forLanguageTags(String tags) {
        if (tags == null || tags.isEmpty()) return getEmptyLocaleList();
        return new LocaleList(Arrays.stream(tags.split(",")).map(Locale::forLanguageTag).toArray(Locale[]::new));
    }

    public Locale get(int index) { return index >= 0 && index < list.length ? list[index] : null; }
    public int size() { return list.length; }
    public boolean isEmpty() { return list.length == 0; }
    public int indexOf(Locale locale) { return Arrays.asList(list).indexOf(locale); }
    public String toLanguageTags() { return Arrays.stream(list).map(Locale::toLanguageTag).collect(Collectors.joining(",")); }

    @Override public boolean equals(Object o) { return o instanceof LocaleList && Arrays.equals(list, ((LocaleList) o).list); }
    @Override public int hashCode() { return Arrays.hashCode(list); }
    @Override public String toString() { return Arrays.toString(list); }
}
