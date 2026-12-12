/// What to open for text typed in the address bar: a web address as it is,
/// a bare domain over https, a magnet link, or else a Google search.
String addressToUrl(String text) {
  final t = text.trim();
  if (t.isEmpty) return 'about:blank';
  if (RegExp(r'^(https?|file|about):', caseSensitive: false).hasMatch(t) || t.toLowerCase().startsWith('magnet:?')) return t;
  final domainLike = !t.contains(' ') && RegExp(r'^(localhost|[\w-]+(\.[\w-]+)+)(:\d+)?(/.*)?$').hasMatch(t);
  if (domainLike) return 'https://$t';
  return 'https://www.google.com/search?q=${Uri.encodeQueryComponent(t)}';
}

/// A short label for a bookmark: the page title, else the site.
String bookmarkLabel(String title, String url) {
  final t = title.trim();
  if (t.isNotEmpty && t.length <= 28) return t;
  if (t.isNotEmpty) return '${t.substring(0, 26)}…';
  final h = Uri.tryParse(url)?.host ?? url;
  return h.startsWith('www.') ? h.substring(4) : h;
}
