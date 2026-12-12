/// Headers to send when downloading from one site: some file hosts only serve a
/// file when the request says which page it came from, or looks like a browser.
class SiteRule {
  SiteRule({required this.host, this.referer, this.userAgent});

  /// A domain such as `files.example.org`; it also covers its subdomains.
  final String host;
  final String? referer;
  final String? userAgent;

  bool get isEmpty => (referer ?? '').isEmpty && (userAgent ?? '').isEmpty;

  /// Whether this rule is for [url].
  bool matches(String url) {
    final h = Uri.tryParse(url)?.host.toLowerCase();
    if (h == null || h.isEmpty) return false;
    final want = host.toLowerCase();
    return h == want || h.endsWith('.$want');
  }

  /// The host part of a link, or what was typed, without `www.`.
  static String? hostOf(String text) {
    final t = text.trim();
    final h = (Uri.tryParse(t.contains('://') ? t : 'https://$t')?.host ?? '').toLowerCase();
    if (h.isEmpty || !h.contains('.')) return null;
    return h.startsWith('www.') ? h.substring(4) : h;
  }

  Map<String, dynamic> toJson() => {'host': host, if (referer != null) 'referer': referer, if (userAgent != null) 'userAgent': userAgent};
  static SiteRule fromJson(Map<String, dynamic> j) =>
      SiteRule(host: j['host'] as String, referer: j['referer'] as String?, userAgent: j['userAgent'] as String?);
}

/// The most specific rule for [url] (the longest matching domain), if any.
SiteRule? ruleFor(String url, List<SiteRule> rules) {
  SiteRule? best;
  for (final r in rules) {
    if (r.matches(url) && (best == null || r.host.length > best.host.length)) best = r;
  }
  return best;
}

/// A common desktop browser, for sites that turn other programs away.
const browserUserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
