import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:xml/xml.dart';

import '../core/models.dart';
import '../core/store.dart';
import '../platform/contracts.dart';

enum FeedKind { rss, atom, opds }

/// Something to download from an entry: an RSS enclosure or an OPDS acquisition link.
class FeedLink {
  const FeedLink({required this.url, this.type, this.size, this.label});
  final String url;
  final String? type;
  final int? size;
  final String? label;

  bool get isTorrent => type == 'application/x-bittorrent' || url.toLowerCase().split('?').first.endsWith('.torrent');

  /// A short name for the format: EPUB, PDF, Torrent, ZIP…
  String get format {
    if (label != null && label!.isNotEmpty) return label!;
    if (isTorrent) return 'Torrent';
    final t = (type ?? '').toLowerCase();
    for (final (k, v) in const [
      ('epub', 'EPUB'), ('pdf', 'PDF'), ('mobi', 'Kindle'), ('kepub', 'Kobo'), ('fb2', 'FB2'), ('cbz', 'CBZ'), ('zip', 'ZIP'), //
      ('plain', 'Text'), ('html', 'HTML'), ('audio', 'Audio'), ('video', 'Video'), ('x-msdownload', 'Program'),
    ]) {
      if (t.contains(k)) return v;
    }
    final ext = Uri.tryParse(url)?.pathSegments.lastOrNull?.split('.');
    return ext != null && ext.length > 1 ? ext.last.toUpperCase() : 'File';
  }
}

/// One item or entry in a feed.
class FeedEntry {
  FeedEntry({required this.title, this.summary, this.updated, this.author, this.cover, this.page, this.downloads = const [], this.navigation, this.content});
  final String title;
  final String? summary;
  final DateTime? updated;
  final String? author;
  final String? cover;

  /// A web page about it (opened in the browser).
  final String? page;
  final List<FeedLink> downloads;

  /// OPDS: another catalog page this entry leads to (a shelf, an author, a genre).
  final String? navigation;

  /// The full article as HTML, when the feed carries it (content:encoded, Atom content).
  final String? content;
}

/// A parsed feed page.
class FeedDoc {
  FeedDoc({required this.url, required this.kind, required this.title, required this.entries, this.subtitle, this.next, this.search, this.searchDescription});
  final String url;
  final FeedKind kind;
  final String title;
  final String? subtitle;
  final List<FeedEntry> entries;

  /// The next page, when the feed is split into pages.
  final String? next;

  /// A search address with `{searchTerms}`, when the catalog offers one (OPDS).
  final String? search;

  /// An OpenSearch description to read the search address from.
  final String? searchDescription;
}

/// A feed you subscribed to.
class FeedSubscription {
  FeedSubscription({required this.url, required this.title, required this.kind});
  final String url;
  String title;
  final FeedKind kind;

  Map<String, dynamic> toJson() => {'url': url, 'title': title, 'kind': kind.name};
  static FeedSubscription fromJson(Map<String, dynamic> j) =>
      FeedSubscription(url: j['url'] as String, title: j['title'] as String? ?? j['url'] as String, kind: FeedKind.values.asNameMap()[j['kind']] ?? FeedKind.rss);
}

// ------------------------------------------------------------- parsing

const _opdsAcquisition = 'http://opds-spec.org/acquisition';

/// Reads RSS 2.0, Atom and OPDS (1.x, Atom-based) feeds. Relative links are
/// resolved against [url].
FeedDoc parseFeed(String xml, String url) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xml);
  } catch (_) {
    throw InkException('That address didn’t return a feed.', hint: 'It isn’t valid XML.');
  }
  final root = doc.rootElement;
  String abs(String href) => Uri.parse(url).resolve(href.trim()).toString();
  String? text(XmlElement? e) {
    final t = e?.innerText.trim();
    return t == null || t.isEmpty ? null : t;
  }

  XmlElement? child(XmlElement e, String local) => e.childElements.where((c) => c.name.local == local).firstOrNull;
  Iterable<XmlElement> children(XmlElement e, String local) => e.childElements.where((c) => c.name.local == local);

  switch (root.name.local) {
    case 'rss':
    case 'RDF':
      final ch = child(root, 'channel') ?? root;
      final items = (root.name.local == 'RDF' ? children(root, 'item') : children(ch, 'item')).toList();
      // Some feeds put the same made-up length on every enclosure; don't show it.
      final lengths = [for (final it in items) for (final enc in children(it, 'enclosure')) enc.getAttribute('length')];
      final fakeSize = lengths.length >= 5 && lengths.toSet().length == 1;
      return FeedDoc(
        url: url,
        kind: FeedKind.rss,
        title: text(child(ch, 'title')) ?? url,
        subtitle: _plain(text(child(ch, 'description'))),
        entries: [
          for (final it in items)
            FeedEntry(
              title: text(child(it, 'title')) ?? 'Untitled',
              summary: _plain(text(child(it, 'description'))),
              content: text(child(it, 'encoded')),
              updated: _date(text(child(it, 'pubDate')) ?? text(child(it, 'date'))),
              author: text(child(it, 'creator')) ?? text(child(it, 'author')),
              page: text(child(it, 'link')) == null ? null : abs(text(child(it, 'link'))!),
              cover: [
                if (text(child(it, 'imageurl')) case final u?) abs(u),
                for (final m in it.childElements)
                  if ((m.name.local == 'thumbnail' || (m.name.local == 'content' && (m.getAttribute('medium') == 'image' || (m.getAttribute('type') ?? '').startsWith('image/')))) && m.getAttribute('url') != null)
                    abs(m.getAttribute('url')!),
                if (RegExp(r'''<img[^>]+src=["']([^"']+)''', caseSensitive: false).firstMatch(text(child(it, 'description')) ?? '') case final m?) abs(m.group(1)!),
                if (RegExp(r'''<img[^>]+src=["']([^"']+)''', caseSensitive: false).firstMatch(text(child(it, 'encoded')) ?? '') case final m?) abs(m.group(1)!),
              ].where(_webImage).firstOrNull,
              downloads: [
                for (final enc in children(it, 'enclosure'))
                  if (enc.getAttribute('url') != null)
                    FeedLink(url: abs(enc.getAttribute('url')!), type: enc.getAttribute('type'), size: fakeSize ? null : int.tryParse(enc.getAttribute('length') ?? '')),
              ],
            ),
        ],
      );
    case 'feed':
      final links = children(root, 'link').toList();
      String? feedLink(bool Function(String rel, String type) test) {
        for (final l in links) {
          final href = l.getAttribute('href');
          if (href != null && test(l.getAttribute('rel') ?? '', l.getAttribute('type') ?? '')) return abs(href);
        }
        return null;
      }

      final entries = children(root, 'entry').toList();
      final isOpds = links.any((l) => (l.getAttribute('type') ?? '').contains('opds-catalog')) ||
          entries.any((e) => children(e, 'link').any((l) => (l.getAttribute('rel') ?? '').startsWith(_opdsAcquisition)));
      final search = feedLink((rel, type) => rel == 'search' && type.contains('atom') && type.isNotEmpty) ??
          links.where((l) => l.getAttribute('rel') == 'search' && (l.getAttribute('href') ?? '').contains('{searchTerms}')).map((l) => abs(l.getAttribute('href')!)).firstOrNull;
      return FeedDoc(
        url: url,
        kind: isOpds ? FeedKind.opds : FeedKind.atom,
        title: text(child(root, 'title')) ?? url,
        subtitle: _plain(text(child(root, 'subtitle'))),
        next: feedLink((rel, _) => rel == 'next'),
        search: search != null && search.contains('%7BsearchTerms%7D') ? search.replaceAll('%7BsearchTerms%7D', '{searchTerms}') : search,
        searchDescription: feedLink((rel, type) => rel == 'search' && type.contains('opensearchdescription')),
        entries: [
          for (final e in entries) _atomEntry(e, abs, text, child, children),
        ],
      );
    default:
      throw InkException('That address didn’t return a feed.', hint: 'Ink reads RSS, Atom and OPDS feeds.');
  }
}

FeedEntry _atomEntry(
  XmlElement e,
  String Function(String) abs,
  String? Function(XmlElement?) text,
  XmlElement? Function(XmlElement, String) child,
  Iterable<XmlElement> Function(XmlElement, String) children,
) {
  final downloads = <FeedLink>[];
  String? cover, thumb, page, nav;
  for (final l in children(e, 'link')) {
    final href = l.getAttribute('href');
    if (href == null) continue;
    final rel = l.getAttribute('rel') ?? 'alternate';
    final type = l.getAttribute('type') ?? '';
    if (rel.startsWith(_opdsAcquisition) && !rel.endsWith('/buy') && !rel.endsWith('/subscribe') && !rel.endsWith('/sample')) {
      downloads.add(FeedLink(url: abs(href), type: type, size: int.tryParse(l.getAttribute('length') ?? ''), label: l.getAttribute('title')));
    } else if (rel == 'enclosure') {
      downloads.add(FeedLink(url: abs(href), type: type, size: int.tryParse(l.getAttribute('length') ?? '')));
    } else if (rel == 'http://opds-spec.org/image' || rel == 'http://opds-spec.org/cover') {
      cover = abs(href);
    } else if (rel.contains('thumbnail')) {
      thumb = abs(href);
    } else if (type.contains('opds-catalog') || rel == 'subsection' || type.contains('atom+xml')) {
      nav ??= abs(href);
    } else if (rel == 'alternate' && (type.isEmpty || type.contains('html'))) {
      page ??= abs(href);
    }
  }
  final author = child(e, 'author');
  return FeedEntry(
    title: text(child(e, 'title')) ?? 'Untitled',
    summary: _plain(text(child(e, 'summary')) ?? text(child(e, 'content'))),
    content: text(child(e, 'content')),
    updated: _date(text(child(e, 'updated')) ?? text(child(e, 'published'))),
    author: author == null ? null : text(child(author, 'name')),
    cover: [
      ?cover,
      ?thumb,
      for (final m in e.childElements)
        if ((m.name.local == 'thumbnail' || (m.name.local == 'content' && m.getAttribute('medium') == 'image')) && m.getAttribute('url') != null) abs(m.getAttribute('url')!),
      if (RegExp(r'''<img[^>]+src=["']([^"']+)''', caseSensitive: false).firstMatch(text(child(e, 'content')) ?? '') case final m?) abs(m.group(1)!),
    ].where(_webImage).firstOrNull,
    page: page,
    downloads: downloads,
    navigation: downloads.isEmpty ? nav : null,
  );
}

/// Covers Ink can load (not inline data: icons).
bool _webImage(String u) => u.startsWith('http://') || u.startsWith('https://');

/// Feed text often carries HTML; keep the words.
String? _plain(String? s) {
  if (s == null) return null;
  final t = s
      .replaceAll(RegExp(r'<br\s*/?>|</p>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll(RegExp(r'\n\s*\n+'), '\n')
      .trim();
  return t.isEmpty ? null : t;
}

const _months = {'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, 'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12};

/// ISO 8601 (Atom) or RFC 822 (`Tue, 10 Jun 2025 04:00:00 GMT`, RSS).
DateTime? _date(String? s) {
  if (s == null) return null;
  final iso = DateTime.tryParse(s);
  if (iso != null) return iso;
  final m = RegExp(r'(\d{1,2})\s+([A-Za-z]{3})\w*\s+(\d{4})(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?)?').firstMatch(s);
  if (m == null) return null;
  final mon = _months[m.group(2)!.toLowerCase()];
  if (mon == null) return null;
  return DateTime.utc(int.parse(m.group(3)!), mon, int.parse(m.group(1)!), int.tryParse(m.group(4) ?? '') ?? 0, int.tryParse(m.group(5) ?? '') ?? 0, int.tryParse(m.group(6) ?? '') ?? 0);
}

/// A "checking your browser" page (Cloudflare and the like) instead of the content.
bool isBotCheck(String body) {
  final head = body.length > 20000 ? body.substring(0, 20000) : body;
  return RegExp(r'just a moment|cf-chl|challenge-platform|attention required|checking your browser|verify you are human', caseSensitive: false).hasMatch(head);
}

/// The feed a web page links to (`<link rel="alternate" type="application/rss+xml">`).
String? discoverFeed(String html, String url) {
  for (final m in RegExp(r'<link\b[^>]*>', caseSensitive: false).allMatches(html)) {
    final tag = m.group(0)!;
    String? attr(String n) => RegExp('$n\\s*=\\s*["\']([^"\']+)', caseSensitive: false).firstMatch(tag)?.group(1);
    final type = (attr('type') ?? '').toLowerCase();
    if ((attr('rel') ?? '').toLowerCase().contains('alternate') && (type.contains('rss') || type.contains('atom')) && attr('href') != null) {
      return Uri.parse(url).resolve(attr('href')!.replaceAll('&amp;', '&')).toString();
    }
  }
  return null;
}

/// The Atom search address inside an OpenSearch description, if it has one.
String? parseOpenSearch(String xml, String url) {
  try {
    final doc = XmlDocument.parse(xml);
    for (final u in doc.descendantElements.where((e) => e.name.local == 'Url')) {
      final t = u.getAttribute('template');
      final type = u.getAttribute('type') ?? '';
      if (t != null && t.contains('{searchTerms}') && (type.contains('atom') || type.contains('opds') || type.contains('rss'))) {
        return Uri.parse(url).resolve(t).toString().replaceAll('%7BsearchTerms%7D', '{searchTerms}');
      }
    }
  } catch (_) {}
  return null;
}

// ------------------------------------------------------------- service

/// Feeds you subscribe to, and reading them.
class FeedSourceService extends ChangeNotifier {
  FeedSourceService(this._http, this._store);
  final InkHttpClient _http;
  final Store _store;
  final List<FeedSubscription> _feeds = [];
  static const _key = 'feeds';

  List<FeedSubscription> get feeds => List.unmodifiable(_feeds);

  Future<void> load() async {
    final j = await _store.readJson(_key);
    if (j is! List) return;
    for (final f in j) {
      try {
        _feeds.add(FeedSubscription.fromJson(Map<String, dynamic>.from(f as Map)));
      } catch (_) {}
    }
  }

  void _save() {
    _store.writeLater(_key, () => [for (final f in _feeds) f.toJson()]);
    notifyListeners();
  }

  /// Fetches and parses one feed page. A web page's address works too: Ink
  /// follows the feed link the page names.
  Future<FeedDoc> fetch(String url) async {
    var u = url.trim();
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(u)) {
      if (!RegExp(r'^[\w-]+(\.[\w-]+)+(/\S*)?$').hasMatch(u)) throw InkException('Paste a feed or website address, like https://example.com/rss');
      u = 'https://$u';
    }
    final page = await getPage(u, accept: 'application/atom+xml, application/rss+xml, application/xml;q=0.9, */*;q=0.8');
    try {
      return parseFeed(page.body, page.url);
    } on InkException {
      const accept = 'application/atom+xml, application/rss+xml, application/xml;q=0.9, */*;q=0.8';
      final alt = discoverFeed(page.body, page.url);
      if (alt != null && alt != page.url) {
        final feed = await getPage(alt, accept: accept);
        return parseFeed(feed.body, feed.url);
      }
      // No feed link on the page: try where sites usually put one.
      final home = Uri.parse(page.url);
      for (final path in const ['/feed', '/rss', '/rss.xml', '/feed.xml', '/rss/index.xml', '/index.xml', '/atom.xml', '/feeds/posts/default']) {
        try {
          final feed = await getPage(home.replace(path: path, query: '').toString().replaceFirst(RegExp(r'\?$'), ''), accept: accept);
          return parseFeed(feed.body, feed.url);
        } catch (_) {}
      }
      throw InkException('No feed found at that address.', hint: 'Look for an RSS link on the site and paste that.');
    }
  }

  /// Downloads a page.
  Future<({String url, String body})> getPage(String url, {String accept = 'text/html,application/xhtml+xml,*/*;q=0.8'}) async {
    final InkResponse r;
    try {
      r = await _http.get(url, headers: {'Accept': accept}).timeout(const Duration(seconds: 25));
    } on TimeoutException {
      throw InkException('The site didn’t answer in time.');
    }
    final body = r.decode();
    if (!r.ok) {
      if (const {403, 429, 503}.contains(r.status) && isBotCheck(body)) {
        throw InkException('This site only lets browsers in, not apps.', hint: 'Read it in the Web tab instead.');
      }
      throw InkException('The site answered with HTTP ${r.status}.');
    }
    return (url: r.url.isNotEmpty ? r.url : url, body: body);
  }

  /// The search address for a catalog page (reading its OpenSearch description if needed).
  Future<String?> searchTemplate(FeedDoc d) async {
    if (d.search != null) return d.search;
    if (d.searchDescription == null) return null;
    try {
      final r = await _http.get(d.searchDescription!).timeout(const Duration(seconds: 15));
      return r.ok ? parseOpenSearch(r.decode(), d.searchDescription!) : null;
    } catch (_) {
      return null;
    }
  }

  static String searchUrl(String template, String query) => template.replaceAll('{searchTerms}', Uri.encodeQueryComponent(query.trim()));

  void subscribe(FeedDoc d, {String? title}) {
    _feeds.removeWhere((f) => f.url == d.url);
    _feeds.add(FeedSubscription(url: d.url, title: title ?? d.title, kind: d.kind));
    _save();
  }

  /// Follows a feed without fetching it first (starter sources).
  void subscribeUrl(String url, String title) {
    if (_feeds.any((f) => f.url == url)) return;
    _feeds.add(FeedSubscription(url: url, title: title, kind: FeedKind.rss));
    _save();
  }

  void rename(FeedSubscription f, String title) {
    f.title = title;
    _save();
  }

  void unsubscribe(FeedSubscription f) {
    _feeds.removeWhere((x) => x.url == f.url);
    _save();
  }

  void restore(FeedSubscription f, int at) {
    _feeds.insert(at.clamp(0, _feeds.length), f);
    _save();
  }

  // backup
  List<Map<String, dynamic>> exportJson() => [for (final f in _feeds) f.toJson()];
  void importJson(List<dynamic> l) {
    for (final x in l) {
      try {
        final f = FeedSubscription.fromJson(Map<String, dynamic>.from(x as Map));
        if (!_feeds.any((e) => e.url == f.url)) _feeds.add(f);
      } catch (_) {}
    }
    _save();
  }
}
