import '../anime/aniyomi.dart';
import '../core/models.dart';
import '../sources/filters.dart';
import '../sources/source.dart';

/// IReader repository index (index.min.json) → novel listings. IReader's layout:
/// `apk/<apk>` and `icon/<apk without .apk>.png` next to the index.
List<ExtensionListing> parseIReaderIndex(String repoUrl, dynamic json) {
  if (json is! List) throw InkException('Not an IReader repository index', hint: repoUrl);
  final base = repoUrl.substring(0, repoUrl.lastIndexOf('/'));
  return [
    for (final raw in json)
      if (raw is Map && raw['pkg'] != null && raw['apk'] != null)
        ExtensionListing(
          id: raw['pkg'],
          name: (raw['name'] as String? ?? raw['pkg']).replaceFirst(RegExp(r'^IReader:?\s*'), ''),
          kind: MediaKind.novel,
          lang: aniyomiLangName(raw['lang'] as String? ?? ''),
          version: raw['version']?.toString() ?? '${raw['code'] ?? ''}',
          downloadUrl: '$base/apk/${raw['apk']}',
          repoUrl: repoUrl,
          iconUrl: '$base/icon/${(raw['apk'] as String).replaceFirst(RegExp(r'\.apk$'), '')}.png',
          nsfw: raw['nsfw'] == 1 || raw['nsfw'] == true,
          raw: {...Map<String, dynamic>.from(raw), 'format': 'ireader'},
        ),
  ];
}

/// Whether [l] comes from an IReader repository (installed through ink-bridge).
bool isIReaderListing(ExtensionListing l) => l.raw['format'] == 'ireader';

/// One source of an installed IReader novel extension, run by ink-bridge.
/// The bridge answers in the same shapes as for anime and manga.
class IReaderSource extends NovelSource {
  IReaderSource(this._client, this.ref, {this.baseUrl});

  final BridgeClient _client;
  @override
  final SourceRef ref;
  final String? baseUrl;

  String get _sid => ref.id.substring('ireader:'.length);

  Future<dynamic> _call(String op, {Object? body, Map<String, String>? query}) => _client.novel(_sid, op, body: body, query: query);

  Entry _entry(Map m) => Entry(
        sourceId: ref.id,
        kind: MediaKind.novel,
        path: m['url'] ?? '',
        title: (m['title'] ?? '').toString().trim(),
        cover: m['thumbnail_url'],
        author: m['author'],
        artist: m['artist'],
        summary: m['description'],
        genres: (m['genre'] as String? ?? '').split(RegExp(r'\s*,\s*')).where((g) => g.isNotEmpty).toList(),
        status: EntryStatus.fromAniyomi(m['status'] as int?),
        extra: Map<String, dynamic>.from(m),
      );

  Map<String, dynamic> _novel(Entry e) => {
        ...e.extra,
        'url': e.path,
        'title': e.title,
        'thumbnail_url': e.cover,
      };

  CatalogPage _page(dynamic r) {
    final m = Map<String, dynamic>.from(r);
    return CatalogPage(
      (m['animes'] as List).cast<Map>().map(_entry).toList(),
      hasNextPage: m['hasNextPage'] == true,
    );
  }

  @override
  Future<CatalogPage> popular(int page) async => _page(await _call('popular', query: {'page': '$page'}));

  @override
  Future<CatalogPage> latest(int page) async => _page(await _call('latest', query: {'page': '$page'}));

  @override
  Future<CatalogPage> search(String query, int page) async => _page(await _call('search', body: {'query': query, 'page': page}));

  @override
  Future<List<SourceFilter>> filters() async => parseAniyomiFilters(await _call('filters'));

  @override
  Future<CatalogPage> filtered(String query, List<SourceFilter> filters, int page) async =>
      _page(await _call('search', body: {'query': query, 'page': page, 'filters': aniyomiFiltersJson(filters)}));

  @override
  Future<(Entry, List<Unit>)> details(Entry entry, {void Function(String status)? onProgress}) async {
    final d = _entry(Map<String, dynamic>.from(await _call('details', body: _novel(entry))));
    final detailed = Entry(
      sourceId: ref.id,
      kind: MediaKind.novel,
      path: entry.path,
      title: d.title.isEmpty ? entry.title : d.title,
      cover: d.cover ?? entry.cover,
      author: d.author ?? entry.author,
      artist: d.artist,
      summary: d.summary ?? entry.summary,
      genres: d.genres.isEmpty ? entry.genres : d.genres,
      status: d.status,
      extra: d.extra,
    );
    onProgress?.call('Loading chapters');
    final chs = (await _call('chapters', body: _novel(detailed)) as List).cast<Map>();
    final units = [
      for (final m in chs)
        Unit(
          path: m['url'],
          name: (m['name'] ?? '').toString(),
          number: switch (m['chapter_number']) { num n when n >= 0 => n.toDouble(), _ => null },
          date: m['date_upload'] is num && m['date_upload'] > 0
              ? DateTime.fromMillisecondsSinceEpoch((m['date_upload'] as num).toInt()).toIso8601String()
              : null,
          scanlator: m['scanlator'],
          extra: Map<String, dynamic>.from(m),
        ),
    ];
    return (detailed, readingOrder(units));
  }

  @override
  Future<String> chapter(Unit unit) async {
    final r = await _call('content', body: {...unit.extra, 'url': unit.path, 'name': unit.name});
    final html = (r is Map ? r['html'] : null) as String? ?? '';
    if (html.trim().isEmpty) throw InkException('This chapter came back empty.', hint: 'The site may have changed, or the chapter may need a login.');
    return html;
  }

  @override
  String? webUrl(Entry entry) {
    if (entry.path.startsWith('http')) return entry.path;
    return baseUrl == null ? null : '$baseUrl${entry.path}';
  }
}

/// IReader sources list chapters in the site's order, which may be newest first.
/// Ink stores reading order (first chapter first), so flip a list that runs backwards.
List<Unit> readingOrder(List<Unit> units) {
  if (units.length < 2) return units;
  final a = units.first, b = units.last;
  if (a.number != null && b.number != null && a.number != b.number) {
    return a.number! > b.number! ? units.reversed.toList() : units;
  }
  if (a.date != null && b.date != null && a.date != b.date) {
    return a.date!.compareTo(b.date!) > 0 ? units.reversed.toList() : units;
  }
  return units;
}
