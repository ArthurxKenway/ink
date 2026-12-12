import 'package:flutter_test/flutter_test.dart';
import 'package:ink/feeds/feed_source_service.dart';
import 'package:ink/news/article.dart';
import 'package:ink/news/news_service.dart';

const _page = '''
<html><head>
<title>Site | A story</title>
<meta property="og:title" content="Big &amp; important story">
<meta property="og:image" content="/img/hero.jpg">
<meta property="og:site_name" content="Daily Example">
<meta name="author" content="Sam Writer">
<meta property="article:published_time" content="2026-12-12T09:30:00Z">
</head><body>
<header><nav><a href="/">Home</a> <a href="/world">World</a></nav></header>
<div class="share-bar">Share on everything</div>
<main>
 <article>
  <h1>Big &amp; important story</h1>
  <p>The first paragraph explains what happened today in some useful detail for readers.</p>
  <figure><img src="/img/inline.jpg" width="800"><figcaption>A picture of it</figcaption></figure>
  <p>Advertisement</p>
  <h2>What comes next</h2>
  <p>The second paragraph says what people expect to happen next, with more words in it.</p>
  <blockquote>Someone said something quotable about the whole thing.</blockquote>
  <ul><li>One point</li><li>Another point</li></ul>
  <p>The third paragraph wraps it up so the reader knows where things stand now.</p>
  <div class="related-stories"><p>Other story you might like</p></div>
 </article>
</main>
<aside><p>Most popular this week, a long list of other links nobody asked for.</p></aside>
<footer><p>Copyright and lots of links that are definitely not the article text.</p></footer>
<script>var ads = 1;</script>
</body></html>''';

void main() {
  test('pulls the article out of a page', () {
    final a = extractArticle(_page, 'https://news.example/world/story');
    expect(a.title, 'Big & important story');
    expect(a.image, 'https://news.example/img/hero.jpg');
    expect(a.site, 'Daily Example');
    expect(a.byline, 'Sam Writer');
    expect(a.published, DateTime.utc(2026, 12, 12, 9, 30));
    final kinds = [
      for (final b in a.blocks)
        switch (b) {
          ArticleText(kind: TextKind.paragraph) => 'p:${b.text.split(' ').first}',
          ArticleText() => '${b.kind.name}:${b.text.split(' ').first}',
          ArticleImage() => 'img:${b.url.split('/').last}:${b.caption}',
        },
    ];
    expect(kinds, ['p:The', 'img:inline.jpg:A picture of it', 'heading:What', 'p:The', 'quote:Someone', 'bullet:One', 'bullet:Another', 'p:The']);
    expect(a.blocks.whereType<ArticleText>().any((b) => b.text.contains('Share') || b.text.contains('popular') || b.text.contains('Other story')), isFalse);
  });

  test('finds the feed a site links to', () {
    expect(
      discoverFeed('<head><link rel="alternate" type="application/rss+xml" title="RSS" href="/rss?a=1&amp;b=2"></head>', 'https://site.example/news/'),
      'https://site.example/rss?a=1&b=2',
    );
    expect(discoverFeed('<link rel="stylesheet" href="/a.css">', 'https://site.example/'), isNull);
  });

  test('recognises browser-check pages', () {
    expect(isBotCheck('<html><title>Just a moment...</title><script src="/cdn-cgi/challenge-platform/x"></script>'), isTrue);
    expect(isBotCheck('<rss><channel><title>News</title></channel></rss>'), isFalse);
  });

  test('keeps the full text feeds carry, and its pictures', () {
    final d = parseFeed('''<?xml version="1.0"?>
<rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel><title>Games</title>
<item><title>A review</title><link>https://g.example/review</link>
<description>Short version.</description>
<content:encoded><![CDATA[<p><img src="https://g.example/shot.jpg"></p><p>The long version of the review.</p>]]></content:encoded>
</item></channel></rss>''', 'https://g.example/rss');
    final e = d.entries.single;
    expect(e.content, contains('The long version'));
    expect(e.cover, 'https://g.example/shot.jpg');
  });

  test('starter sources are distinct feed addresses', () {
    expect(starterSources.map((s) => s.url).toSet().length, starterSources.length);
    expect(starterSources.take(3).map((s) => s.name), ['BBC News', 'CNN', 'IGN']);
  });
}
