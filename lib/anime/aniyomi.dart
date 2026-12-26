import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../core/models.dart';
import '../platform/platform.dart';
import '../sources/filters.dart';
import '../sources/source.dart';

/// Talks to the ink-bridge sidecar (see docs/ANIYOMI_BRIDGE.md).
class BridgeClient {
  BridgeClient(InkHttpClient http, Uri base, String token) : this.lazy(http, () async => (base: base, token: token));

  /// A client that asks [connect] where the bridge is before each request, so it can
  /// start the bridge when it's needed and survive it being restarted.
  BridgeClient.lazy(this._http, this._connect);

  final InkHttpClient _http;
  final Future<({Uri base, String token})> Function() _connect;

  static String newToken() {
    final r = Random.secure();
    return List.generate(24, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  Future<dynamic> _req(String method, String path, {Object? body, Map<String, String>? query}) async {
    final c = await _connect();
    final uri = c.base.replace(path: path, queryParameters: query);
    final res = await _http.send(InkRequest(
      uri.toString(),
      method: method,
      headers: {'X-Ink-Token': c.token, if (body != null) 'Content-Type': 'application/json'},
      body: body == null ? null : utf8.encode(jsonEncode(body)),
    ));
    final text = res.decode('utf-8');
    if (!res.ok) {
      String msg = 'Bridge error ${res.status}';
      String? kind;
      try {
        final j = jsonDecode(text);
        msg = j['error'] ?? msg;
        kind = j['kind'];
      } catch (_) {}
      throw InkException(msg,
          hint: kind == 'cloudflare'
              ? 'The site is asking for a browser check (usually Cloudflare). Wait a few minutes and retry, or turn on Private DNS and Split connection start in Settings → Network if it’s blocked where you are.'
              : null);
    }
    return text.isEmpty ? null : jsonDecode(text);
  }

  Future<Map<String, dynamic>> health() async => Map<String, dynamic>.from(await _req('GET', '/health'));
  Future<List<dynamic>> extensions() async => await _req('GET', '/extensions') as List;
  /// [type] names a bridge add-on (for example `cloudstream`) for extensions that aren't APKs.
  Future<Map<String, dynamic>> install(String pkg, String apkUrl, String? iconUrl, {String? type, String? name}) async =>
      Map<String, dynamic>.from(await _req('POST', '/extensions/install', body: {
        'pkg': pkg,
        'apkUrl': apkUrl,
        'iconUrl': iconUrl,
        'type': ?type,
        'name': ?name,
      }));
  Future<void> uninstall(String pkg) => _req('DELETE', '/extensions/$pkg');

  Future<dynamic> source(String id, String op, {Object? body, Map<String, String>? query}) =>
      _req(body == null ? 'GET' : 'POST', '/sources/$id/$op', body: body, query: query);

  /// The same calls for a manga (Mihon) source.
  Future<dynamic> manga(String id, String op, {Object? body, Map<String, String>? query}) =>
      _req(body == null ? 'GET' : 'POST', '/manga/$id/$op', body: body, query: query);

  /// Installed Shosetsu novel extensions (Lua scripts the bridge runs).
  Future<List<dynamic>> shosetsuExtensions() async => await _req('GET', '/shosetsu') as List;
  Future<Map<String, dynamic>> installShosetsu(Map<String, Object?> body) async =>
      Map<String, dynamic>.from(await _req('POST', '/shosetsu/install', body: body));
  Future<void> uninstallShosetsu(int id) => _req('DELETE', '/shosetsu/$id');

  /// A call on one installed Shosetsu extension.
  Future<dynamic> shosetsu(String id, String op, {Object? body, Map<String, String>? query}) =>
      _req(body == null ? 'GET' : 'POST', '/shosetsu/$id/$op', body: body, query: query);

  /// The same calls for a novel (IReader) source.
  Future<dynamic> novel(String id, String op, {Object? body, Map<String, String>? query}) =>
      _req(body == null ? 'GET' : 'POST', '/novel/$id/$op', body: body, query: query);

  /// A manga page's picture, through the source (it may need the site's cookies or unscramble it).
  Future<Uint8List> mangaImage(String id, Map<String, dynamic> page) async {
    final c = await _connect();
    final res = await _http.send(InkRequest(
      c.base.replace(path: '/manga/$id/image').toString(),
      method: 'POST',
      headers: {'X-Ink-Token': c.token, 'Content-Type': 'application/json'},
      body: utf8.encode(jsonEncode(page)),
    ));
    if (!res.ok) {
      String msg = 'Couldn’t load this page (${res.status})';
      try {
        msg = jsonDecode(res.decode('utf-8'))['error'] ?? msg;
      } catch (_) {}
      throw InkException(msg);
    }
    return Uint8List.fromList(res.bytes);
  }
}

/// Aniyomi repository index (index.min.json) → listings.
List<ExtensionListing> parseAniyomiIndex(String repoUrl, dynamic json, {MediaKind kind = MediaKind.anime}) {
  if (json is! List) throw InkException(kind == MediaKind.manga ? 'Not a Mihon repository index' : 'Not an Aniyomi repository index', hint: repoUrl);
  final base = repoUrl.substring(0, repoUrl.lastIndexOf('/'));
  return [
    for (final raw in json)
      if (raw is Map && raw['pkg'] != null && raw['apk'] != null)
        ExtensionListing(
          id: raw['pkg'],
          name: (raw['name'] as String? ?? raw['pkg']).replaceFirst(RegExp(r'^(Aniyomi|Tachiyomi|Mihon):\s*'), ''),
          kind: kind,
          lang: aniyomiLangName(raw['lang'] as String? ?? ''),
          version: raw['version']?.toString() ?? '${raw['code'] ?? ''}',
          downloadUrl: '$base/apk/${raw['apk']}',
          repoUrl: repoUrl,
          iconUrl: '$base/icon/${raw['pkg']}.png',
          nsfw: raw['nsfw'] == 1 || raw['nsfw'] == true,
          site: (raw['sources'] as List?)?.whereType<Map>().map((s) => s['baseUrl']).whereType<String>().firstOrNull,
          raw: Map<String, dynamic>.from(raw),
        ),
  ];
}

String aniyomiLangName(String code) => const {
      'all': 'Multi',
      'en': 'English',
      'es': 'Español',
      'pt-BR': 'Português (BR)',
      'fr': 'Français',
      'de': 'Deutsch',
      'it': 'Italiano',
      'ar': 'العربية',
      'id': 'Indonesia',
      'ru': 'Русский',
      'tr': 'Türkçe',
      'ja': '日本語',
      'hi': 'हिन्दी',
      'pl': 'Polski',
      'uk': 'Українська',
      'vi': 'Tiếng Việt',
    }[code] ??
    code;

/// One source exposed by an installed Aniyomi extension.
class AniyomiSource extends AnimeSource {
  AniyomiSource(this._client, this.ref, {this.baseUrl});

  final BridgeClient _client;
  @override
  final SourceRef ref;
  final String? baseUrl;

  String get _sid => ref.id.substring('ani:'.length);

  Entry _entry(Map m) => Entry(
        sourceId: ref.id,
        kind: MediaKind.anime,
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

  Map<String, dynamic> _sanime(Entry e) => {
        'title': e.title,
        'thumbnail_url': e.cover,
        ...e.extra,
        'url': e.path, // last: details may come back without one
      };

  CatalogPage _page(dynamic r) {
    final m = Map<String, dynamic>.from(r);
    return CatalogPage(
      (m['animes'] as List).cast<Map>().map(_entry).toList(),
      hasNextPage: m['hasNextPage'] == true,
    );
  }

  @override
  Future<CatalogPage> popular(int page) async =>
      _page(await _client.source(_sid, 'popular', query: {'page': '$page'}));

  @override
  Future<CatalogPage> latest(int page) async =>
      _page(await _client.source(_sid, 'latest', query: {'page': '$page'}));

  @override
  Future<CatalogPage> search(String query, int page) async =>
      _page(await _client.source(_sid, 'search', body: {'query': query, 'page': page}));

  @override
  Future<CatalogPage> adjusted(SourceList list, Map<String, dynamic> adjust, int page, {String query = '', List<SourceFilter>? filters}) async =>
      _page(await _client.source(_sid, list.name, body: {
        'page': page,
        'adjust': adjust,
        if (list == SourceList.search) 'query': query,
        if (list == SourceList.search && filters != null) 'filters': aniyomiFiltersJson(filters),
      }));

  @override
  Future<List<SourceFilter>> filters() async => parseAniyomiFilters(await _client.source(_sid, 'filters'));

  @override
  Future<CatalogPage> filtered(String query, List<SourceFilter> filters, int page) async => _page(await _client.source(
        _sid,
        'search',
        body: {'query': query, 'page': page, 'filters': aniyomiFiltersJson(filters)},
      ));

  @override
  Future<(Entry, List<Unit>)> details(Entry entry, {void Function(String status)? onProgress}) async {
    final d = _entry(Map<String, dynamic>.from(await _client.source(_sid, 'details', body: _sanime(entry))));
    final detailed = Entry(
      sourceId: ref.id,
      kind: MediaKind.anime,
      path: entry.path,
      title: d.title.isEmpty ? entry.title : d.title,
      cover: d.cover ?? entry.cover,
      author: d.author,
      artist: d.artist,
      summary: d.summary,
      genres: d.genres,
      status: d.status,
      extra: d.extra,
    );
    onProgress?.call('Loading episodes');
    final eps = (await _client.source(_sid, 'episodes', body: _sanime(detailed)) as List).cast<Map>();
    // Aniyomi lists newest first; Ink stores reading order.
    final units = eps.reversed
        .map((m) => Unit(
              path: m['url'],
              name: (m['name'] ?? '').toString(),
              number: (m['episode_number'] as num?)?.toDouble(),
              date: m['date_upload'] is num && m['date_upload'] > 0
                  ? DateTime.fromMillisecondsSinceEpoch((m['date_upload'] as num).toInt()).toIso8601String()
                  : null,
              scanlator: m['scanlator'],
              extra: Map<String, dynamic>.from(m),
            ))
        .toList();
    return (detailed, units);
  }

  @override
  Future<List<VideoStream>> videos(Unit episode) async {
    final r = await _client.source(_sid, 'videos', body: {'url': episode.path, 'name': episode.name, ...episode.extra});
    return (r as List).cast<Map>().map((v) {
      List<MediaTrack> tracks(dynamic l) =>
          (l as List? ?? const []).cast<Map>().map((t) => MediaTrack(t['url'], t['lang'] ?? '')).toList();
      return VideoStream(
        url: (v['videoUrl'] ?? v['url']) as String,
        quality: v['quality'] ?? '',
        headers: Map<String, String>.from(v['headers'] ?? const {}),
        subtitles: tracks(v['subtitleTracks']),
        audio: tracks(v['audioTracks']),
      );
    }).toList();
  }

  @override
  String? webUrl(Entry entry) {
    if (entry.path.startsWith('http')) return entry.path;
    return baseUrl == null ? null : '$baseUrl${entry.path}';
  }
}


/// One source of an installed Mihon (Tachiyomi) manga extension, run by ink-bridge.
/// The bridge answers in the same shapes as for anime; chapters come as episodes.
class MihonSource extends MangaSource {
  MihonSource(this._client, this.ref, {this.baseUrl});

  final BridgeClient _client;
  @override
  final SourceRef ref;
  final String? baseUrl;

  String get _sid => ref.id.substring('manga:'.length);

  Entry _entry(Map m) => Entry(
        sourceId: ref.id,
        kind: MediaKind.manga,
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

  Map<String, dynamic> _smanga(Entry e) => {
        'title': e.title,
        'thumbnail_url': e.cover,
        ...e.extra,
        'url': e.path, // last: details may come back without one
      };

  CatalogPage _page(dynamic r) {
    final m = Map<String, dynamic>.from(r);
    return CatalogPage(
      (m['animes'] as List).cast<Map>().map(_entry).toList(),
      hasNextPage: m['hasNextPage'] == true,
    );
  }

  @override
  Future<CatalogPage> popular(int page) async => _page(await _client.manga(_sid, 'popular', query: {'page': '$page'}));

  @override
  Future<CatalogPage> latest(int page) async => _page(await _client.manga(_sid, 'latest', query: {'page': '$page'}));

  @override
  Future<CatalogPage> search(String query, int page) async =>
      _page(await _client.manga(_sid, 'search', body: {'query': query, 'page': page}));

  @override
  Future<List<SourceFilter>> filters() async => parseAniyomiFilters(await _client.manga(_sid, 'filters'));

  @override
  Future<CatalogPage> filtered(String query, List<SourceFilter> filters, int page) async =>
      _page(await _client.manga(_sid, 'search', body: {'query': query, 'page': page, 'filters': aniyomiFiltersJson(filters)}));

  @override
  Future<(Entry, List<Unit>)> details(Entry entry, {void Function(String status)? onProgress}) async {
    final d = _entry(Map<String, dynamic>.from(await _client.manga(_sid, 'details', body: _smanga(entry))));
    final detailed = Entry(
      sourceId: ref.id,
      kind: MediaKind.manga,
      path: entry.path,
      title: d.title.isEmpty ? entry.title : d.title,
      cover: d.cover ?? entry.cover,
      author: d.author,
      artist: d.artist,
      summary: d.summary,
      genres: d.genres,
      status: d.status,
      extra: d.extra,
    );
    onProgress?.call('Loading chapters');
    final chs = (await _client.manga(_sid, 'chapters', body: _smanga(detailed)) as List).cast<Map>();
    // Mihon lists newest first; Ink stores reading order.
    final units = chs.reversed
        .map((m) => Unit(
              path: m['url'],
              name: (m['name'] ?? '').toString(),
              number: (m['chapter_number'] as num?)?.toDouble(),
              date: m['date_upload'] is num && m['date_upload'] > 0
                  ? DateTime.fromMillisecondsSinceEpoch((m['date_upload'] as num).toInt()).toIso8601String()
                  : null,
              scanlator: m['scanlator'],
              extra: Map<String, dynamic>.from(m),
            ))
        .toList();
    return (detailed, units);
  }

  @override
  Future<List<MangaPage>> pages(Unit chapter) async {
    final r = await _client.manga(_sid, 'pages', body: {'url': chapter.path, 'name': chapter.name, ...chapter.extra});
    return [
      for (final p in (r as List).cast<Map>())
        MangaPage(index: (p['index'] as num?)?.toInt() ?? 0, url: p['url'] as String? ?? '', imageUrl: p['imageUrl'] as String?),
    ];
  }

  @override
  Future<Uint8List> image(MangaPage page) => _client.mangaImage(_sid, page.toJson());

  @override
  String? webUrl(Entry entry) {
    if (entry.path.startsWith('http')) return entry.path;
    return baseUrl == null ? null : '$baseUrl${entry.path}';
  }
}
