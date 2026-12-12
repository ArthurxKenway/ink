import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

/// One piece of an article, in reading order.
sealed class ArticleBlock {
  const ArticleBlock();
}

class ArticleText extends ArticleBlock {
  const ArticleText(this.text, {this.kind = TextKind.paragraph});
  final String text;
  final TextKind kind;
}

enum TextKind { paragraph, heading, quote, bullet }

class ArticleImage extends ArticleBlock {
  const ArticleImage(this.url, {this.caption});
  final String url;
  final String? caption;
}

/// An article boiled down for reading: words and pictures, without the site around it.
class Article {
  const Article({required this.title, required this.blocks, this.image, this.byline, this.published, this.site});
  final String title;
  final String? image, byline, site;
  final DateTime? published;
  final List<ArticleBlock> blocks;

  /// How much readable text there is.
  int get textLength => blocks.whereType<ArticleText>().fold(0, (n, b) => n + b.text.length);
}

final _junk = RegExp(
  r'comment|related|share|social|newsletter|promo|advert|sponsor|sidebar|footer|navbar|nav-|menu|subscribe|recirc|outbrain|taboola|'
  r'popular|trending|signup|sign-up|cookie|consent|paywall|breadcrumb|byline-share|author-bio|tags|more-stories|read-more|video-player',
  caseSensitive: false,
);

/// Pulls the article out of a web page (or the HTML a feed carries).
Article extractArticle(String source, String url, {String? fallbackTitle}) {
  final doc = html.parse(source);
  final base = Uri.tryParse(url);
  String? abs(String? u) {
    if (u == null || u.trim().isEmpty || u.startsWith('data:')) return null;
    final r = base?.resolve(u.trim()).toString() ?? u.trim();
    return r.startsWith('http') ? r : null;
  }

  String? meta(List<String> names) {
    for (final n in names) {
      final e = doc.querySelector('meta[property="$n"]') ?? doc.querySelector('meta[name="$n"]');
      final c = e?.attributes['content']?.trim();
      if (c != null && c.isNotEmpty) return c;
    }
    return null;
  }

  final title = meta(['og:title', 'twitter:title']) ?? doc.querySelector('h1')?.text.trim() ?? doc.querySelector('title')?.text.trim() ?? fallbackTitle ?? '';
  final image = abs(meta(['og:image', 'twitter:image', 'twitter:image:src']));
  // Some sites put a profile link here instead of a name.
  final byline = [meta(['author', 'article:author', 'parsely-author', 'sailthru.author'])].where((b) => b != null && !b.contains('://') && b.length < 80).firstOrNull;
  final site = meta(['og:site_name', 'application-name']);
  final published = DateTime.tryParse(meta(['article:published_time', 'og:article:published_time', 'parsely-pub-date', 'pubdate', 'date']) ?? '');

  // Drop what is never the article.
  for (final e in doc.querySelectorAll('script, style, noscript, iframe, nav, header, footer, aside, form, button, svg, template, [hidden], [aria-hidden="true"]')) {
    e.remove();
  }
  final body = doc.body;
  if (body == null) return Article(title: title, blocks: const [], image: image, byline: byline, site: site, published: published);
  for (final e in body.querySelectorAll('[class], [id]').toList()) {
    final tag = e.localName;
    if (tag == 'article' || tag == 'main' || tag == 'body') continue;
    final key = '${e.className} ${e.id}';
    if (_junk.hasMatch(key) && e.querySelectorAll('p').length < 3) e.remove();
  }

  // The element holding most of the paragraph text is the article.
  final scores = <Element, int>{};
  for (final p in body.querySelectorAll('p')) {
    final len = p.text.trim().length;
    if (len < 40) continue;
    final parent = p.parent;
    if (parent != null) scores[parent] = (scores[parent] ?? 0) + len;
    final grand = parent?.parent;
    if (grand != null) scores[grand] = (scores[grand] ?? 0) + len ~/ 2;
  }
  Element root = body;
  final articles = body.querySelectorAll('article');
  if (articles.isNotEmpty) {
    final best = (articles..sort((a, b) => b.text.length.compareTo(a.text.length))).first;
    if (best.querySelectorAll('p').length >= 3) root = best;
  }
  if (root == body && scores.isNotEmpty) {
    root = scores.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }

  final blocks = <ArticleBlock>[];
  final seenImages = <String>{?image};
  String clean(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();
  String? imgSrc(Element img) {
    final srcset = img.attributes['srcset'] ?? img.attributes['data-srcset'];
    final fromSet = srcset?.split(',').map((s) => s.trim().split(' ').first).where((s) => s.isNotEmpty).lastOrNull;
    return abs(img.attributes['data-src'] ?? img.attributes['data-lazy-src'] ?? img.attributes['src'] ?? fromSet);
  }

  void addImage(Element img, {String? caption}) {
    final src = imgSrc(img);
    if (src == null || seenImages.contains(src)) return;
    final w = int.tryParse(img.attributes['width'] ?? '');
    if (w != null && w < 120) return; // icons and avatars
    seenImages.add(src);
    blocks.add(ArticleImage(src, caption: caption == null || caption.isEmpty ? null : caption));
  }

  void walk(Element e) {
    for (final c in e.children) {
      final tag = c.localName;
      switch (tag) {
        case 'p':
          final t = clean(c.text);
          if (t.isNotEmpty && !RegExp(r'^(advertisement|ad|sponsored)$', caseSensitive: false).hasMatch(t)) blocks.add(ArticleText(t));
          for (final img in c.querySelectorAll('img')) {
            addImage(img);
          }
        case 'h1':
          break; // the title, shown already
        case 'h2' || 'h3' || 'h4':
          final t = clean(c.text);
          if (t.isNotEmpty) blocks.add(ArticleText(t, kind: TextKind.heading));
        case 'blockquote':
          final t = clean(c.text);
          if (t.isNotEmpty) blocks.add(ArticleText(t, kind: TextKind.quote));
        case 'ul' || 'ol':
          for (final li in c.children.where((x) => x.localName == 'li')) {
            final t = clean(li.text);
            if (t.isNotEmpty) blocks.add(ArticleText(t, kind: TextKind.bullet));
          }
        case 'figure' || 'picture':
          final img = c.querySelector('img');
          if (img != null) addImage(img, caption: clean(c.querySelector('figcaption')?.text ?? ''));
        case 'img':
          addImage(c);
        default:
          walk(c);
      }
    }
  }

  walk(root);
  // A paragraph repeated straight after itself is a layout leftover.
  final out = <ArticleBlock>[];
  for (final b in blocks) {
    if (b is ArticleText && out.lastOrNull is ArticleText && (out.last as ArticleText).text == b.text) continue;
    out.add(b);
  }
  return Article(title: _unescape(title), blocks: out, image: image, byline: byline, site: site, published: published);
}

String _unescape(String s) => s.contains('&') ? (html.parseFragment(s).text ?? s) : s;
