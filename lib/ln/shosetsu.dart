import '../anime/aniyomi.dart';
import '../core/models.dart';
import '../sources/filters.dart';
import '../sources/source.dart';

/// The index URL of a Shosetsu repository: [url] itself when it names a .json
/// file, else `index.json` under it.
String shosetsuIndexUrl(String url) {
  final u = url.trim();
  if (u.toLowerCase().endsWith('.json')) return u;
  return '${u.endsWith('/') ? u.substring(0, u.length - 1) : u}/index.json';
}

/// Shosetsu repository index (index.json) → novel listings. Shosetsu's layout:
/// scripts at `src/<lang>/<fileName>.lua` and shared libraries at `lib/<name>.lua`,
/// next to the index.
List<ExtensionListing> parseShosetsuIndex(String repoUrl, dynamic json) {
  final scripts = json is Map ? json['scripts'] : null;
  if (scripts is! List) throw InkException('Not a Shosetsu repository index', hint: repoUrl);
  final index = shosetsuIndexUrl(repoUrl);
  final base = index.substring(0, index.lastIndexOf('/'));
  return [
    for (final raw in scripts)
      if (raw is Map && raw['id'] is num && raw['fileName'] is String)
        ExtensionListing(
          id: 'shosetsu:${(raw['id'] as num).toInt()}',
          name: (raw['name'] ?? raw['fileName']).toString(),
          kind: MediaKind.novel,
          lang: aniyomiLangName(raw['lang'] as String? ?? ''),
          version: raw['ver']?.toString() ?? '0',
          downloadUrl: '$base/src/${raw['lang'] ?? ''}/${raw['fileName']}.lua',
          repoUrl: index,
          iconUrl: (raw['imageURL'] as String?)?.trim().isEmpty == true ? null : raw['imageURL'] as String?,
          raw: {...Map<String, dynamic>.from(raw), 'format': 'shosetsu'},
        ),
  ];
}

/// Whether [l] comes from a Shosetsu repository (installed into ink-bridge).
bool isShosetsuListing(ExtensionListing l) => l.raw['format'] == 'shosetsu';

/// The bridge's numeric id of a `shosetsu:<id>` listing or extension id.
int? shosetsuId(String id) => id.startsWith('shosetsu:') ? int.tryParse(id.substring('shosetsu:'.length)) : null;

/// What [BridgeClient.installShosetsu] sends for a listing.
Map<String, Object?> shosetsuInstallBody(ExtensionListing l) => {
      'id': shosetsuId(l.id),
      'name': l.name,
      'lang': l.raw['lang'] ?? '',
      'version': l.version,
      'scriptUrl': l.downloadUrl,
      'repoUrl': l.repoUrl,
      'iconUrl': l.iconUrl,
      'md5': l.raw['md5'],
    };

/// A source ref for one installed Shosetsu extension, as the bridge lists it.
SourceRef shosetsuRef(Map e) => SourceRef(
      id: 'shosetsu:${e['id']}',
      name: (e['name'] ?? 'Shosetsu ${e['id']}').toString(),
      kind: MediaKind.novel,
      lang: aniyomiLangName(e['lang'] as String? ?? ''),
      iconUrl: e['iconUrl'] as String?,
      site: e['baseUrl'] as String?,
      extensionId: 'shosetsu:${e['id']}',
      supportsLatest: e['supportsLatest'] != false,
    );

/// One installed Shosetsu novel extension (a Lua script), run by ink-bridge.
class ShosetsuSource extends NovelSource {
  ShosetsuSource(this._client, this.ref);

  final BridgeClient _client;
  @override
  final SourceRef ref;

  String get _sid => ref.id.substring('shosetsu:'.length);

  Future<dynamic> _call(String op, {Object? body, Map<String, String>? query}) => _client.shosetsu(_sid, op, body: body, query: query);

  Entry _entry(Map m) => Entry(
        sourceId: ref.id,
        kind: MediaKind.novel,
        path: (m['link'] ?? '').toString(),
        title: (m['title'] ?? '').toString().trim(),
        cover: m['imageURL'] as String?,
        extra: {if (m['webUrl'] != null) 'webUrl': m['webUrl']},
      );

  CatalogPage _page(dynamic r) {
    final m = Map<String, dynamic>.from(r);
    return CatalogPage(
      (m['novels'] as List? ?? const []).cast<Map>().map(_entry).where((e) => e.path.isNotEmpty).toList(),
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
    final r = Map<String, dynamic>.from(await _call('details', body: {'link': entry.path}));
    List<String> strs(dynamic v) => [for (final s in (v as List? ?? const [])) if (s.toString().trim().isNotEmpty) s.toString().trim()];
    String? text(dynamic v) {
      final t = v?.toString().trim();
      return t == null || t.isEmpty ? null : t;
    }

    final authors = strs(r['authors']), artists = strs(r['artists']);
    final d = Entry(
      sourceId: ref.id,
      kind: MediaKind.novel,
      path: entry.path,
      title: text(r['title']) ?? entry.title,
      cover: r['imageURL'] as String? ?? entry.cover,
      author: authors.isEmpty ? null : authors.join(', '),
      artist: artists.isEmpty ? null : artists.join(', '),
      summary: text(r['description']),
      genres: strs(r['genres']),
      status: EntryStatus.fromAniyomi(r['status'] as int?),
      extra: {if (r['webUrl'] != null) 'webUrl': r['webUrl']},
    );
    // The bridge already gives reading order.
    final units = [
      for (final c in (r['chapters'] as List? ?? const []).cast<Map>())
        Unit(
          path: c['link'].toString(),
          name: (c['title'] ?? '').toString().trim(),
          date: text(c['release']),
          extra: {if (c['webUrl'] != null) 'webUrl': c['webUrl']},
        ),
    ];
    return (d, units);
  }

  @override
  Future<String> chapter(Unit unit) async {
    final r = await _call('passage', body: {'link': unit.path});
    final html = (r is Map ? r['html'] : null)?.toString() ?? '';
    if (html.trim().isEmpty) throw InkException('The source returned an empty chapter.');
    return html;
  }

  @override
  String? webUrl(Entry entry) {
    final w = entry.extra['webUrl'];
    if (w is String && w.isNotEmpty) return w;
    if (entry.path.startsWith('http')) return entry.path;
    final site = ref.site;
    return site == null ? null : Uri.parse(site.endsWith('/') ? site : '$site/').resolve(entry.path).toString();
  }
}
