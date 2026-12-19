import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../core/store.dart';
import '../platform/contracts.dart';

/// A Stremio addon the user installed by pasting its manifest URL.
///
/// Every address comes from the user; Ink ships with none.
class AddonManifest {
  AddonManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.baseUrl,
    this.description = '',
    this.idPrefixes = const [],
    this.types = const [],
    this.resources = const [],
    this.catalogs = const [],
    this.logo,
    this.configurable = false,
    this.raw = const {},
  });

  final String id;
  final String name;
  final String version;
  final String description;

  /// The manifest URL without `/manifest.json`. Configuration segments
  /// (`https://host/<config>/manifest.json`) are kept.
  final String baseUrl;

  /// IDs this addon answers for, e.g. `tt`, `kitsu:`. Empty means any.
  final List<String> idPrefixes;

  /// Content types, e.g. `movie`, `series`, `anime`.
  final List<String> types;

  /// Resources it serves, with their own type/prefix limits when given.
  final List<AddonResource> resources;

  /// Lists it offers to browse (Popular, Top rated…) and search.
  final List<AddonCatalog> catalogs;
  final String? logo;

  /// It has a setup page (`/configure`) where you enter options such as a debrid key.
  final bool configurable;

  /// The manifest as the addon sent it, kept so nothing is lost on save.
  final Map<String, dynamic> raw;

  String get configureUrl => '$baseUrl/configure';

  /// Turns whatever the user pasted into the addon's base URL:
  /// trims spaces, turns `stremio://` into `https://`, drops `/manifest.json`
  /// and any query or trailing slash, keeps the path in front of it.
  static String normalizeUrl(String input) {
    var s = input.trim();
    if (s.startsWith('stremio://')) s = 'https://${s.substring('stremio://'.length)}';
    if (!s.contains('://')) s = 'https://$s';
    // Plain string trimming: configuration segments stay exactly as pasted.
    s = s.split('#').first.split('?').first;
    if (s.endsWith('/manifest.json')) s = s.substring(0, s.length - '/manifest.json'.length);
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  bool get servesStreams => resources.any((r) => r.name == 'stream');

  /// Whether this addon says it can return streams for [type] / [id].
  bool canStream(String type, String id) => serves('stream', type, id);

  /// Whether this addon offers [resource] (`stream`, `meta`) for [type] / [id].
  bool serves(String resource, String type, String id) {
    final r = resources.where((r) => r.name == resource).firstOrNull;
    if (r == null) return false;
    final ts = r.types ?? types;
    final ps = r.idPrefixes ?? idPrefixes;
    return (ts.isEmpty || ts.contains(type)) && (ps.isEmpty || ps.any(id.startsWith));
  }

  factory AddonManifest.fromJson(Map<String, dynamic> j, String baseUrl) {
    List<String> strs(Object? v) => v is List ? [for (final x in v) if (x is String) x] : const [];
    final resources = <AddonResource>[];
    for (final r in (j['resources'] as List? ?? const [])) {
      if (r is String) {
        resources.add(AddonResource(r));
      } else if (r is Map && r['name'] is String) {
        resources.add(AddonResource(
          r['name'] as String,
          types: r['types'] == null ? null : strs(r['types']),
          idPrefixes: r['idPrefixes'] == null ? null : strs(r['idPrefixes']),
        ));
      }
    }
    final id = j['id'], name = j['name'], version = j['version'];
    if (id is! String || name is! String) throw const FormatException('Not a Stremio addon manifest (no id or name).');
    return AddonManifest(
      id: id,
      name: name,
      version: version is String ? version : '$version',
      description: j['description'] is String ? j['description'] as String : '',
      baseUrl: baseUrl,
      idPrefixes: strs(j['idPrefixes']),
      types: strs(j['types']),
      resources: resources,
      logo: j['logo'] is String ? j['logo'] as String : null,
      catalogs: [
        for (final c in (j['catalogs'] as List? ?? const []))
          if (c is Map && c['type'] is String && c['id'] is String) AddonCatalog.fromJson(Map<String, dynamic>.from(c)),
      ],
      configurable: j['behaviorHints'] is Map && ((j['behaviorHints'] as Map)['configurable'] == true || (j['behaviorHints'] as Map)['configurationRequired'] == true),
      raw: Map<String, dynamic>.from(j)..remove('baseUrl'),
    );
  }

  Map<String, dynamic> toJson() => raw.isNotEmpty
      ? {...raw, 'baseUrl': baseUrl}
      : {
          'id': id,
          'name': name,
          'version': version,
          'description': description,
          'baseUrl': baseUrl,
          'idPrefixes': idPrefixes,
          'types': types,
          'resources': [for (final r in resources) r.toJson()],
          if (logo != null) 'logo': logo,
        };

  static AddonManifest fromStored(Map<String, dynamic> j) => AddonManifest.fromJson(j, j['baseUrl'] as String);
}

class AddonResource {
  const AddonResource(this.name, {this.types, this.idPrefixes});
  final String name;
  final List<String>? types;
  final List<String>? idPrefixes;

  Object toJson() => types == null && idPrefixes == null ? name : {'name': name, 'types': ?types, 'idPrefixes': ?idPrefixes};
}

/// A list an addon offers: `type` + `id`, and which extras (search, genre) it takes.
class AddonCatalog {
  AddonCatalog({required this.type, required this.id, required this.name, this.searchable = false, this.searchOnly = false, this.genres = const [], this.genreRequired = false});
  final String type;
  final String id;
  final String name;
  final bool searchable;

  /// Answers only to searches, so it's no use as a row.
  final bool searchOnly;
  final List<String> genres;
  final bool genreRequired;

  factory AddonCatalog.fromJson(Map<String, dynamic> j) {
    var searchable = false, searchOnly = false, genreRequired = false;
    var genres = <String>[];
    for (final e in (j['extra'] as List? ?? const [])) {
      if (e is! Map) continue;
      if (e['name'] == 'search') {
        searchable = true;
        if (e['isRequired'] == true) searchOnly = true;
      }
      if (e['name'] == 'genre') {
        genres = [for (final o in (e['options'] as List? ?? const [])) if (o is String) o];
        if (e['isRequired'] == true) genreRequired = true;
      }
    }
    final supported = j['extraSupported'];
    if (supported is List && supported.contains('search')) searchable = true;
    final required = j['extraRequired'];
    if (required is List && required.contains('search')) searchOnly = true;
    if (required is List && required.contains('genre')) genreRequired = true;
    if (genres.isEmpty && j['genres'] is List) genres = [for (final o in j['genres'] as List) if (o is String) o];
    final name = j['name'] is String && (j['name'] as String).isNotEmpty ? j['name'] as String : j['id'] as String;
    return AddonCatalog(type: j['type'] as String, id: j['id'] as String, name: name, searchable: searchable, searchOnly: searchOnly, genres: genres, genreRequired: genreRequired);
  }
}

/// A movie, show or other title an addon described.
class AddonMeta {
  AddonMeta({
    required this.id,
    required this.type,
    required this.name,
    this.poster,
    this.background,
    this.logo,
    this.description,
    this.releaseInfo,
    this.rating,
    this.runtime,
    this.genres = const [],
    this.cast = const [],
    this.videos = const [],
  });

  final String id;
  final String type;
  final String name;
  final String? poster, background, logo, description, releaseInfo, rating, runtime;
  final List<String> genres;
  final List<String> cast;

  /// Episodes, for shows. Empty for a movie.
  final List<AddonVideo> videos;

  bool get isMovie => type == 'movie' || videos.isEmpty;

  factory AddonMeta.fromJson(Map<String, dynamic> j) {
    String? str(String k) => j[k] is String && (j[k] as String).trim().isNotEmpty ? (j[k] as String).trim() : (j[k] is num ? '${j[k]}' : null);
    List<String> strs(Object? v) => v is List ? [for (final x in v) if (x is String) x] : const [];
    final links = j['links'] is List ? [for (final l in j['links'] as List) if (l is Map) l] : const <Map>[];
    List<String> fromLinks(String cat) => [for (final l in links) if (l['category'] == cat && l['name'] is String) l['name'] as String];
    final id = j['id'], name = j['name'];
    if (id is! String || name is! String) throw const FormatException('Not a title');
    final videos = [
      for (final v in (j['videos'] as List? ?? const []))
        if (v is Map && v['id'] is String) AddonVideo.fromJson(Map<String, dynamic>.from(v)),
    ]..sort(AddonVideo.order);
    final genres = strs(j['genres']);
    final cast = strs(j['cast']);
    return AddonMeta(
      id: id,
      type: j['type'] is String ? j['type'] as String : 'movie',
      name: name,
      poster: str('poster'),
      background: str('background'),
      logo: str('logo'),
      description: str('description'),
      releaseInfo: str('releaseInfo') ?? str('year'),
      rating: str('imdbRating'),
      runtime: str('runtime'),
      genres: genres.isNotEmpty ? genres : fromLinks('Genres'),
      cast: cast.isNotEmpty ? cast : fromLinks('Cast'),
      videos: videos,
    );
  }

  /// Seasons in order, specials (season 0) last.
  List<int> get seasons {
    final s = {for (final v in videos) v.season ?? 1}.toList()..sort();
    if (s.length > 1 && s.first == 0) s.add(s.removeAt(0));
    return s;
  }
}

class AddonVideo {
  AddonVideo({required this.id, required this.title, this.season, this.episode, this.released, this.thumbnail, this.overview});
  final String id;
  final String title;
  final int? season, episode;
  final DateTime? released;
  final String? thumbnail, overview;

  factory AddonVideo.fromJson(Map<String, dynamic> j) {
    final season = (j['season'] as num?)?.toInt();
    final episode = ((j['episode'] ?? j['number']) as num?)?.toInt();
    final t = (j['title'] ?? j['name']);
    return AddonVideo(
      id: j['id'] as String,
      title: t is String && t.trim().isNotEmpty ? t.trim() : (episode != null ? 'Episode $episode' : j['id'] as String),
      season: season,
      episode: episode,
      released: j['released'] is String ? DateTime.tryParse(j['released'] as String) : null,
      thumbnail: j['thumbnail'] as String?,
      overview: (j['overview'] ?? j['description']) as String?,
    );
  }

  static int order(AddonVideo a, AddonVideo b) {
    // Specials (season 0) go last, so playing on never lands in them.
    int key(AddonVideo v) => v.season == 0 ? 1 << 20 : v.season ?? 1;
    final s = key(a).compareTo(key(b));
    if (s != 0) return s;
    final e = (a.episode ?? 0).compareTo(b.episode ?? 0);
    if (e != 0) return e;
    return (a.released ?? DateTime(0)).compareTo(b.released ?? DateTime(0));
  }

  bool get upcoming => released != null && released!.isAfter(DateTime.now());
}

/// One stream an addon offered.
class AddonStream {
  AddonStream({
    required this.addonName,
    this.name,
    this.title,
    this.url,
    this.infoHash,
    this.fileIdx,
    this.headers = const {},
    this.subtitles = const [],
    this.trackers = const [],
  });

  /// Which addon it came from.
  final String addonName;

  /// Short label (often the source and quality).
  final String? name;

  /// Longer details; `description` in newer addons.
  final String? title;

  /// A direct address Ink can play.
  final String? url;

  /// A torrent. Ink lists these but doesn't play them.
  final String? infoHash;
  final int? fileIdx;

  /// Request headers the addon asks for (`behaviorHints.proxyHeaders.request`).
  final Map<String, String> headers;
  final List<({String url, String lang})> subtitles;

  /// Trackers for a torrent, from `sources` (`tracker:udp://…`).
  final List<String> trackers;

  bool get isDirect => url != null && (url!.startsWith('http://') || url!.startsWith('https://'));
  bool get isTorrent => !isDirect && infoHash != null && RegExp(r'^[0-9a-fA-F]{40}$|^[a-zA-Z2-7]{32}$').hasMatch(infoHash!);

  /// Plays now: a direct link, or a torrent while the built-in engine runs.
  bool get playable => isDirect || (isTorrent && torrentPlayable);

  /// Set by the stream engine while it's running.
  static bool torrentPlayable = false;

  factory AddonStream.fromJson(Map<String, dynamic> j, String addonName) {
    final hints = j['behaviorHints'];
    final req = hints is Map ? (hints['proxyHeaders'] is Map ? (hints['proxyHeaders'] as Map)['request'] : null) : null;
    return AddonStream(
      addonName: addonName,
      name: j['name'] as String?,
      title: (j['description'] ?? j['title']) as String?,
      url: j['url'] as String?,
      infoHash: j['infoHash'] as String?,
      fileIdx: (j['fileIdx'] as num?)?.toInt(),
      headers: req is Map ? {for (final e in req.entries) '${e.key}': '${e.value}'} : const {},
      trackers: [
        for (final s in (j['sources'] as List? ?? const []))
          if (s is String && s.startsWith('tracker:')) s.substring('tracker:'.length),
      ],
      subtitles: [
        for (final s in (j['subtitles'] as List? ?? const []))
          if (s is Map && s['url'] is String) (url: s['url'] as String, lang: '${s['lang'] ?? s['id'] ?? ''}'),
      ],
    );
  }
}

/// What one addon answered for a stream request.
class AddonResult {
  AddonResult(this.addon, this.streams, [this.error]);
  final AddonManifest addon;
  final List<AddonStream> streams;
  final Object? error;
}

/// Installed addons and the calls to them.
class StremioAddonService extends ChangeNotifier {
  StremioAddonService(this._http, this._store);
  final InkHttpClient _http;
  final Store _store;
  final List<AddonManifest> _addons = [];

  static const _key = 'addons';
  static const timeout = Duration(seconds: 20);

  List<AddonManifest> get addons => List.unmodifiable(_addons);

  Future<void> load() async {
    final j = await _store.readJson(_key);
    if (j is! List) return;
    for (final a in j) {
      try {
        _addons.add(AddonManifest.fromStored(Map<String, dynamic>.from(a as Map)));
      } catch (_) {}
    }
  }

  void _save() {
    _store.writeLater(_key, () => [for (final a in _addons) a.toJson()]);
    notifyListeners();
  }

  /// Fetches and checks the manifest at [input] (with or without `/manifest.json`).
  Future<AddonManifest> fetchManifest(String input) async {
    final base = AddonManifest.normalizeUrl(input);
    final InkResponse r;
    try {
      r = await _http.get('$base/manifest.json').timeout(timeout);
    } on TimeoutException {
      throw InkException('The addon didn’t answer in time.');
    }
    if (!r.ok) throw InkException('The addon answered with HTTP ${r.status}.', hint: 'Check the address; it should end in manifest.json.');
    final Object? j;
    try {
      j = r.json();
    } catch (_) {
      throw InkException('That address didn’t return a manifest.', hint: 'It returned something other than JSON.');
    }
    if (j is! Map) throw InkException('That address didn’t return a manifest.');
    try {
      return AddonManifest.fromJson(Map<String, dynamic>.from(j), base);
    } on FormatException catch (e) {
      throw InkException(e.message);
    }
  }

  /// Saves an addon; one with the same id is replaced (e.g. new configuration).
  void install(AddonManifest m) {
    final i = _addons.indexWhere((a) => a.id == m.id);
    if (i >= 0) {
      _addons[i] = m;
    } else {
      _addons.add(m);
    }
    _save();
  }

  void remove(AddonManifest m) {
    _addons.removeWhere((a) => a.id == m.id && a.baseUrl == m.baseUrl);
    _save();
  }

  void move(int from, int to) {
    final a = _addons.removeAt(from);
    _addons.insert(to.clamp(0, _addons.length), a);
    _save();
  }

  /// Asks every installed addon that can answer for streams, all at once.
  /// Results arrive as each one finishes.
  Stream<AddonResult> streams(String type, String id) => streamsForAny([type], id);

  /// Like [streams], but each addon is asked with the first of [types] it accepts
  /// (anime addons often say `anime` where others say `series`).
  Stream<AddonResult> streamsForAny(List<String> types, String id) {
    final targets = <(AddonManifest, String)>[
      for (final a in _addons)
        if (types.where((t) => a.canStream(t, id)).firstOrNull case final t?) (a, t),
    ];
    final c = StreamController<AddonResult>();
    if (targets.isEmpty) {
      c.close();
      return c.stream;
    }
    var left = targets.length;
    for (final (a, t) in targets) {
      _streamsFrom(a, t, id).then(c.add).whenComplete(() {
        if (--left == 0) c.close();
      });
    }
    return c.stream;
  }

  Future<AddonResult> _streamsFrom(AddonManifest a, String type, String id) async {
    try {
      final url = '${a.baseUrl}/stream/${Uri.encodeComponent(type)}/${Uri.encodeComponent(id)}.json';
      final r = await _http.get(url).timeout(timeout);
      if (!r.ok) return AddonResult(a, const [], InkException('HTTP ${r.status}'));
      final j = r.json();
      final list = j is Map ? j['streams'] : null;
      return AddonResult(a, [
        for (final s in (list is List ? list : const []))
          if (s is Map) AddonStream.fromJson(Map<String, dynamic>.from(s), a.name),
      ]);
    } on TimeoutException {
      return AddonResult(a, const [], InkException('Timed out'));
    } catch (e) {
      return AddonResult(a, const [], e);
    }
  }

  /// One page of a catalog. [skip] counts titles already shown.
  Future<List<AddonMeta>> catalog(AddonManifest a, AddonCatalog c, {String? search, String? genre, int skip = 0}) async {
    final extra = <String>[
      if (search != null) 'search=${Uri.encodeComponent(search)}',
      if (genre != null) 'genre=${Uri.encodeComponent(genre)}',
      if (skip > 0) 'skip=$skip',
    ];
    final url = '${a.baseUrl}/catalog/${Uri.encodeComponent(c.type)}/${Uri.encodeComponent(c.id)}${extra.isEmpty ? '' : '/${extra.join('&')}'}.json';
    final r = await _http.get(url).timeout(timeout);
    if (!r.ok) throw InkException('${a.name} answered with HTTP ${r.status}.');
    final j = r.json();
    final list = j is Map ? j['metas'] : null;
    return [
      for (final m in (list is List ? list : const []))
        if (m is Map) ?_tryMeta(m),
    ];
  }

  static AddonMeta? _tryMeta(Map m) {
    try {
      return AddonMeta.fromJson(Map<String, dynamic>.from(m));
    } catch (_) {
      return null;
    }
  }

  /// Every catalog you could show as a row, in your addon order.
  List<(AddonManifest, AddonCatalog)> get rows => [
        for (final a in _addons)
          for (final c in a.catalogs)
            if (!c.searchOnly && !c.genreRequired) (a, c),
      ];

  /// Searches every catalog that takes a search; one result per catalog as it arrives.
  Stream<(AddonManifest, AddonCatalog, List<AddonMeta>)> search(String query) {
    final targets = [
      for (final a in _addons)
        for (final c in a.catalogs)
          if (c.searchable) (a, c),
    ];
    final out = StreamController<(AddonManifest, AddonCatalog, List<AddonMeta>)>();
    if (targets.isEmpty) {
      out.close();
      return out.stream;
    }
    var left = targets.length;
    for (final (a, c) in targets) {
      catalog(a, c, search: query).then((l) => out.add((a, c, l)), onError: (_) {}).whenComplete(() {
        if (--left == 0) out.close();
      });
    }
    return out.stream;
  }

  /// Full details (episodes, cast…) from the first addon that has them.
  Future<AddonMeta?> meta(String type, String id) async {
    for (final a in _addons.where((a) => a.serves('meta', type, id))) {
      try {
        final r = await _http.get('${a.baseUrl}/meta/${Uri.encodeComponent(type)}/${Uri.encodeComponent(id)}.json').timeout(timeout);
        if (!r.ok) continue;
        final j = r.json();
        final m = j is Map && j['meta'] is Map ? _tryMeta(j['meta'] as Map) : null;
        if (m != null) return m;
      } catch (_) {}
    }
    return null;
  }

  // ------------------------------------------------------------- showcase art

  final Map<String, ({String? background, String? logo})> _showcase = {};
  bool _showcaseLoaded = false;
  static const _showcaseKey = 'showcase-art';

  static String _norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'\((tv|dub|sub|uncensored)\)|\b(season|part)\s*\d+\b|\b(dub|sub)\b'), ' ')
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  /// A wide background and title logo for something from an extension (an anime,
  /// a novel), found by its name in your own addons' search. Remembered, so each
  /// title is looked up once. Null when no addon knows it.
  Future<({String? background, String? logo})?> showcase(String title) async {
    final key = _norm(title);
    if (key.isEmpty) return null;
    if (!_showcaseLoaded) {
      _showcaseLoaded = true;
      final j = await _store.readJson(_showcaseKey);
      if (j is Map) {
        j.forEach((k, v) {
          if (v is Map) _showcase['$k'] = (background: v['b'] as String?, logo: v['l'] as String?);
        });
      }
    }
    final known = _showcase[key];
    if (known != null) return known.background == null && known.logo == null ? null : known;
    final targets = [
      for (final a in _addons)
        for (final c in a.catalogs)
          if (c.searchable && (c.type == 'series' || c.type == 'movie' || c.type == 'anime')) (a, c),
    ];
    if (targets.isEmpty) return null;
    AddonMeta? best;
    var bestScore = 0;
    final results = await Future.wait([
      for (final (a, c) in targets) catalog(a, c, search: title).timeout(timeout).catchError((_) => <AddonMeta>[]),
    ]);
    for (final l in results) {
      for (final m in l.take(8)) {
        final n = _norm(m.name);
        final score = n == key ? 3 : (n.startsWith(key) || key.startsWith(n) ? 2 : 0);
        if (score == 0) continue;
        final withArt = score * 2 + (m.background != null ? 1 : 0);
        if (withArt > bestScore) {
          bestScore = withArt;
          best = m;
        }
      }
    }
    // Nothing came back at all (offline?): ask again next time.
    if (results.every((l) => l.isEmpty)) return null;
    var bg = best?.background, logo = best?.logo;
    if (best != null && (bg == null || logo == null)) {
      try {
        final full = await meta(best.type, best.id);
        bg ??= full?.background;
        logo ??= full?.logo;
      } catch (_) {}
    }
    final r = (background: bg, logo: logo);
    _showcase[key] = r;
    _store.writeLater(_showcaseKey, () => {
          for (final e in _showcase.entries) e.key: {'b': e.value.background, 'l': e.value.logo},
        });
    return bg == null && logo == null ? null : r;
  }

  bool get hasMetaAddon => _addons.any((a) => a.resources.any((r) => r.name == 'meta'));

  // ------------------------------------------------------------- backup

  List<Map<String, dynamic>> exportJson() => [for (final a in _addons) a.toJson()];

  int importJson(List<dynamic> l) {
    var n = 0;
    for (final x in l) {
      try {
        final m = AddonManifest.fromStored(Map<String, dynamic>.from(x as Map));
        if (!_addons.any((a) => a.id == m.id)) {
          _addons.add(m);
          n++;
        }
      } catch (_) {}
    }
    if (n > 0) _save();
    return n;
  }
}

/// Stremio's ID for one episode: `tt…:season:episode` for IMDb shows,
/// `kitsu:…:episode` for Kitsu anime, the ID itself for a movie.
String addonEpisodeId(String titleId, {required String type, int? season, int? episode}) {
  if (type == 'movie' || episode == null) return titleId;
  if (titleId.startsWith('kitsu:') || titleId.startsWith('mal:') || titleId.startsWith('anilist:')) return '$titleId:$episode';
  return '$titleId:${season ?? 1}:$episode';
}

