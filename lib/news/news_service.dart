import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../core/services.dart';
import '../feeds/feed_source_service.dart';
import 'article.dart';

/// A news site Ink suggests, by its RSS feed.
typedef StarterSource = ({String name, String url, String about});

/// Suggested sources. The first three are followed when News first opens; all
/// of them can be removed, and any site with a feed can be added.
const starterSources = <StarterSource>[
  (name: 'BBC News', url: 'https://feeds.bbci.co.uk/news/rss.xml', about: 'World and UK news'),
  (name: 'CNN', url: 'https://news.google.com/rss/search?q=site:cnn.com&hl=en-US&gl=US&ceid=US:en', about: 'Latest CNN stories, through Google News (CNN stopped updating its own feeds)'),
  (name: 'IGN', url: 'https://feeds.feedburner.com/ign/all', about: 'Games, film and TV'),
  (name: 'The Verge', url: 'https://www.theverge.com/rss/index.xml', about: 'Technology and culture'),
  (name: 'GameSpot', url: 'https://www.gamespot.com/feeds/mashup/', about: 'Games news and reviews'),
  (name: 'Anime News Network', url: 'https://www.animenewsnetwork.com/all/rss.xml?ann-edition=w', about: 'Anime and manga'),
];

/// One story on the front page.
class NewsItem {
  NewsItem(this.entry, this.source);
  final FeedEntry entry;
  final FeedSubscription source;

  bool get _viaGoogle => Uri.tryParse(source.url)?.host == 'news.google.com';

  /// Google News adds " - Site" to every title; the source chip says that already.
  String get title => _viaGoogle ? entry.title.replaceFirst(RegExp(r'\s+-\s+[^-]+$'), '') : entry.title;
  String? get summary => _viaGoogle ? null : entry.summary;
  DateTime? get when => entry.updated;
  String? get link => entry.page;
}

/// The front page: every followed source's latest stories, newest first.
class NewsService extends ChangeNotifier {
  NewsService._();
  static final instance = NewsService._();

  final _cache = <String, ({DateTime at, List<FeedEntry> entries})>{};

  /// Why a source didn't load, by feed address.
  final errors = <String, String>{};
  final _loading = <String>{};
  bool get loading => _loading.isNotEmpty;

  FeedSourceService get _feeds => App.feeds;

  /// Follows the first starter sources the first time News opens.
  Future<void> ensureSeeded() async {
    if (await App.store.readJson('news-seeded') == true) return;
    for (final s in starterSources.take(3)) {
      _feeds.subscribeUrl(s.url, s.name);
    }
    App.store.writeLater('news-seeded', () => true);
  }

  List<NewsItem> items({String? source}) {
    final out = <NewsItem>[];
    for (final f in _feeds.feeds) {
      if (source != null && f.url != source) continue;
      for (final e in _cache[f.url]?.entries ?? const <FeedEntry>[]) {
        out.add(NewsItem(e, f));
      }
    }
    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    out.sort((a, b) => (b.when ?? epoch).compareTo(a.when ?? epoch));
    return out;
  }

  bool loaded(String url) => _cache.containsKey(url);

  /// Loads every source that is new or more than 10 minutes old ([force]: all).
  Future<void> refresh({bool force = false}) => Future.wait([for (final f in _feeds.feeds) _load(f, force)]);

  Future<void> _load(FeedSubscription f, bool force) async {
    final c = _cache[f.url];
    if (!force && c != null && DateTime.now().difference(c.at) < const Duration(minutes: 10)) return;
    if (!_loading.add(f.url)) return;
    notifyListeners();
    try {
      final d = await _feeds.fetch(f.url);
      _cache[f.url] = (at: DateTime.now(), entries: d.entries.take(60).toList());
      errors.remove(f.url);
    } catch (e) {
      errors[f.url] = e is InkException ? e.message : '$e';
    } finally {
      _loading.remove(f.url);
      notifyListeners();
    }
  }

  final _pictures = <String, Future<String?>>{};

  /// A picture for a story whose feed has none: the preview image its page names.
  Future<String?> pictureFor(NewsItem it) {
    final link = it.link;
    if (it.entry.cover != null || link == null || it._viaGoogle) return Future.value(it.entry.cover);
    return _pictures[link] ??= () async {
      try {
        final r = await App.http.get(link, headers: const {'Accept': 'text/html'}).timeout(const Duration(seconds: 15));
        if (!r.ok) return null;
        final body = r.decode();
        final head = body.length > 300000 ? body.substring(0, 300000) : body;
        final m = RegExp(r'''<meta[^>]+(?:property|name)=["'](?:og:image|twitter:image)["'][^>]*content=["']([^"']+)''', caseSensitive: false).firstMatch(head) ??
            RegExp(r'''<meta[^>]+content=["']([^"']+)["'][^>]*(?:property|name)=["'](?:og:image|twitter:image)["']''', caseSensitive: false).firstMatch(head);
        if (m == null) return null;
        final u = Uri.parse(link).resolve(m.group(1)!.replaceAll('&amp;', '&')).toString();
        return u.startsWith('http') ? u : null;
      } catch (_) {
        return null;
      }
    }();
  }

  /// The story to read: the full text the feed carries, or the article pulled
  /// from its page, or at least the summary.
  Future<Article> article(NewsItem it) async {
    final e = it.entry;
    Article withFeedInfo(Article a) => Article(
          title: a.title.isEmpty ? it.title : a.title,
          blocks: a.blocks,
          image: a.image ?? e.cover,
          byline: a.byline ?? e.author,
          published: a.published ?? e.updated,
          site: it.source.title,
        );
    final fromFeed = e.content == null ? null : withFeedInfo(extractArticle('<html><body><article>${e.content}</article></body></html>', e.page ?? it.source.url, fallbackTitle: it.title));
    if (fromFeed != null && fromFeed.textLength >= 1500) return Article(title: it.title, blocks: fromFeed.blocks, image: fromFeed.image, byline: fromFeed.byline, published: fromFeed.published, site: fromFeed.site);
    // Google News links only reach the story through a script; those open on the site.
    if (e.page != null && !it._viaGoogle) {
      try {
        final page = await _feeds.getPage(e.page!);
        final a = withFeedInfo(extractArticle(page.body, page.url, fallbackTitle: it.title));
        if (a.textLength >= 400 && a.textLength >= (fromFeed?.textLength ?? 0)) return a;
      } catch (_) {
        // Fall back to what the feed has.
      }
    }
    if (fromFeed != null && fromFeed.textLength > 0) return Article(title: it.title, blocks: fromFeed.blocks, image: fromFeed.image, byline: fromFeed.byline, published: fromFeed.published, site: fromFeed.site);
    return Article(
      title: it.title,
      blocks: [if (it.summary != null) ArticleText(it.summary!)],
      image: e.cover,
      byline: e.author,
      published: e.updated,
      site: it.source.title,
    );
  }
}
