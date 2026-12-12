import 'package:flutter_test/flutter_test.dart';
import 'package:ink/core/models.dart';
import 'package:ink/feeds/feed_source_service.dart';

const _rss = '''<?xml version="1.0"?>
<rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/" xmlns:dc="http://purl.org/dc/elements/1.1/">
<channel>
  <title>Free games</title>
  <description>&lt;p&gt;New &amp;amp; free&lt;/p&gt;</description>
  <item>
    <title>Tiny Quest</title>
    <link>/games/tiny-quest</link>
    <description><![CDATA[<p>A small <b>adventure</b>.</p>]]></description>
    <pubDate>Tue, 10 Jun 2025 04:00:00 GMT</pubDate>
    <dc:creator>Studio A</dc:creator>
    <media:thumbnail url="https://img.test/tq.png"/>
    <enclosure url="https://files.test/tiny-quest.zip" length="1048576" type="application/zip"/>
  </item>
  <item><title>No file</title><link>https://site.test/post</link></item>
</channel>
</rss>''';

const _opds = '''<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom" xmlns:opds="http://opds-spec.org/2010/catalog">
  <title>Public domain books</title>
  <link rel="search" type="application/opensearchdescription+xml" href="/opensearch.xml"/>
  <link rel="next" type="application/atom+xml;profile=opds-catalog;kind=acquisition" href="?page=2"/>
  <entry>
    <title>Frankenstein</title>
    <author><name>Mary Shelley</name></author>
    <updated>2024-01-02T03:04:05Z</updated>
    <summary>A novel.</summary>
    <link rel="http://opds-spec.org/image" href="/covers/84.jpg" type="image/jpeg"/>
    <link rel="http://opds-spec.org/acquisition" href="/ebooks/84.epub" type="application/epub+zip" length="500000"/>
    <link rel="http://opds-spec.org/acquisition/open-access" href="/ebooks/84.pdf" type="application/pdf"/>
    <link rel="http://opds-spec.org/acquisition/buy" href="/buy/84" type="text/html"/>
    <link rel="alternate" href="/ebooks/84" type="text/html"/>
  </entry>
  <entry>
    <title>Science fiction</title>
    <link rel="subsection" href="/shelves/scifi" type="application/atom+xml;profile=opds-catalog;kind=navigation"/>
  </entry>
</feed>''';

const _osd = '''<?xml version="1.0"?>
<OpenSearchDescription xmlns="http://a9.com/-/spec/opensearch/1.1/">
  <Url type="text/html" template="https://books.test/s?q={searchTerms}"/>
  <Url type="application/atom+xml;profile=opds-catalog" template="/opds/search?q={searchTerms}"/>
</OpenSearchDescription>''';

void main() {
  test('RSS: titles, enclosures, sizes, covers, dates, relative links', () {
    final d = parseFeed(_rss, 'https://feeds.test/free.xml');
    expect(d.kind, FeedKind.rss);
    expect(d.title, 'Free games');
    expect(d.entries, hasLength(2));
    final e = d.entries.first;
    expect(e.title, 'Tiny Quest');
    expect(e.summary, 'A small adventure.');
    expect(e.author, 'Studio A');
    expect(e.page, 'https://feeds.test/games/tiny-quest');
    expect(e.cover, 'https://img.test/tq.png');
    expect(e.updated, DateTime.utc(2025, 6, 10, 4));
    expect(e.downloads.single.url, 'https://files.test/tiny-quest.zip');
    expect(e.downloads.single.size, 1048576);
    expect(e.downloads.single.format, 'ZIP');
    expect(d.entries.last.downloads, isEmpty);

    // itch.io-style <imageurl>, an <img> in the description, and a placeholder length on every enclosure.
    final items = List.generate(5, (i) => '<item><title>B$i</title><description><![CDATA[<img src="https://img.test/$i.png">]]></description><enclosure url="https://f.test/$i.mp3" length="111111" type="audio/mpeg"/></item>').join();
    final ia = parseFeed('<rss><channel><title>T</title><item><title>A</title><imageurl>https://img.test/a.gif</imageurl></item>$items</channel></rss>', 'https://feeds.test/');
    expect(ia.entries.first.cover, 'https://img.test/a.gif');
    expect(ia.entries[1].cover, 'https://img.test/0.png');
    expect(ia.entries[1].downloads.single.size, isNull);
    expect(ia.entries[1].downloads.single.format, 'Audio');
  });

  test('OPDS: acquisition links (not buy), covers, shelves, paging, search', () {
    final d = parseFeed(_opds, 'https://books.test/opds/');
    expect(d.kind, FeedKind.opds);
    expect(d.next, 'https://books.test/opds/?page=2');
    expect(d.searchDescription, 'https://books.test/opensearch.xml');
    final book = d.entries.first;
    expect(book.author, 'Mary Shelley');
    expect(book.cover, 'https://books.test/covers/84.jpg');
    expect(book.page, 'https://books.test/ebooks/84');
    expect(book.downloads.map((l) => l.format), ['EPUB', 'PDF']);
    expect(book.navigation, isNull);
    expect(d.entries.last.navigation, 'https://books.test/shelves/scifi');
    final t = parseOpenSearch(_osd, 'https://books.test/opensearch.xml');
    expect(t, 'https://books.test/opds/search?q={searchTerms}');
    expect(FeedSourceService.searchUrl(t!, 'mary shelley'), 'https://books.test/opds/search?q=mary+shelley');
  });

  test('torrent enclosures are recognised; bad input is explained', () {
    const l = FeedLink(url: 'https://archive.test/download/x/x_archive.torrent');
    expect(l.isTorrent, isTrue);
    expect(l.format, 'Torrent');
    expect(() => parseFeed('<html><body>hi</body></html>', 'https://x.test'), throwsA(isA<InkException>()));
    expect(() => parseFeed('not xml', 'https://x.test'), throwsA(isA<InkException>()));
  });
}
