import 'dart:convert';

import '../core/models.dart';
import '../core/store.dart';
import '../platform/platform.dart';
import '../sources/filters.dart';
import '../sources/source.dart';
import 'ln_runtime.dart';

class InstalledLnPlugin {
  InstalledLnPlugin({
    required this.id,
    required this.name,
    required this.lang,
    required this.version,
    required this.url,
    required this.repoUrl,
    this.iconUrl,
    this.site,
  });

  final String id, name, lang, version, url, repoUrl;
  final String? iconUrl, site;

  SourceRef get ref => SourceRef(
        id: 'ln:$id',
        name: name,
        kind: MediaKind.novel,
        lang: lang,
        iconUrl: iconUrl,
        site: site,
        extensionId: id,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'lang': lang,
        'version': version,
        'url': url,
        'repoUrl': repoUrl,
        'iconUrl': iconUrl,
        'site': site,
      };

  factory InstalledLnPlugin.fromJson(Map<String, dynamic> j) => InstalledLnPlugin(
        id: j['id'],
        name: j['name'],
        lang: j['lang'] ?? '',
        version: j['version'] ?? '0',
        url: j['url'],
        repoUrl: j['repoUrl'] ?? '',
        iconUrl: j['iconUrl'],
        site: j['site'],
      );
}

/// Installs and loads LNReader plugins from LNReader-format repositories.
class LnPlugins {
  LnPlugins(this._http, this._store, this.runtime);

  final InkHttpClient _http;
  final Store _store;
  final LnRuntime runtime;
  final Map<String, InstalledLnPlugin> installed = {};
  final Map<String, LnSource> _loaded = {};

  Future<void> load() async {
    final j = await _store.readJson('ln_installed');
    if (j is List) {
      for (final raw in j) {
        final p = InstalledLnPlugin.fromJson(Map<String, dynamic>.from(raw));
        installed[p.id] = p;
      }
    }
  }

  void _save() => _store.writeLater('ln_installed', () => installed.values.map((p) => p.toJson()).toList());

  /// Reads an LNReader repository index (plugins.min.json).
  Future<List<ExtensionListing>> fetchRepo(String repoUrl) async {
    final res = await _http.get(repoUrl);
    if (!res.ok) throw InkException('Repository returned HTTP ${res.status}', hint: repoUrl);
    final list = res.json();
    if (list is! List) throw InkException('Not an LNReader repository index', hint: repoUrl);
    return [
      for (final raw in list)
        if (raw is Map && raw['id'] != null && raw['url'] != null)
          ExtensionListing(
            id: raw['id'],
            name: raw['name'] ?? raw['id'],
            kind: MediaKind.novel,
            lang: (raw['lang'] as String? ?? '').replaceAll('‎', '').trim(),
            version: raw['version'] ?? '0',
            downloadUrl: raw['url'],
            repoUrl: repoUrl,
            iconUrl: raw['iconUrl'],
            site: raw['site'],
            raw: Map<String, dynamic>.from(raw),
          ),
    ];
  }

  Future<void> install(ExtensionListing l) async {
    final res = await _http.get(l.downloadUrl);
    if (!res.ok) throw InkException('Could not download ${l.name} (HTTP ${res.status})');
    final code = res.decode('utf-8');
    // Validate by loading before committing the install.
    runtime.unload(l.id);
    _loaded.remove(l.id);
    final info = await runtime.load(l.id, code);
    await _store.writeNow('ln_code/${l.id}', code);
    installed[l.id] = InstalledLnPlugin(
      id: l.id,
      name: info['name'] ?? l.name,
      lang: l.lang,
      version: l.version,
      url: l.downloadUrl,
      repoUrl: l.repoUrl,
      iconUrl: l.iconUrl ?? info['icon'],
      site: info['site'] ?? l.site,
    );
    _loaded[l.id] = LnSource(installed[l.id]!, runtime, info);
    _save();
  }

  Future<void> uninstall(String id) async {
    runtime.unload(id);
    _loaded.remove(id);
    installed.remove(id);
    await _store.kv.delete('ln_code/$id');
    _save();
  }

  Future<LnSource> source(String pluginId) async {
    final cached = _loaded[pluginId];
    if (cached != null) return cached;
    final meta = installed[pluginId];
    if (meta == null) throw InkException('Plugin "$pluginId" is not installed');
    final code = await _store.readJson('ln_code/$pluginId');
    if (code is! String) throw InkException('Plugin "$pluginId" is missing its code. Reinstall it.');
    final info = await runtime.load(pluginId, code);
    return _loaded[pluginId] = LnSource(meta, runtime, info);
  }
}

/// An installed LNReader plugin as an Ink source.
class LnSource extends NovelSource {
  LnSource(this.meta, this._rt, this.info);

  final InstalledLnPlugin meta;
  final LnRuntime _rt;
  final Map<String, dynamic> info;

  String get _id => meta.id;

  @override
  SourceRef get ref => meta.ref;

  Map<String, dynamic>? get pluginSettings =>
      info['pluginSettings'] is Map ? Map<String, dynamic>.from(info['pluginSettings']) : null;

  @override
  Map<String, String> get imageHeaders {
    final h = (info['imageRequestInit'] as Map?)?['headers'];
    return h is Map ? h.map((k, v) => MapEntry(k.toString(), v.toString())) : const {};
  }

  Entry _entry(dynamic raw) {
    final m = Map<String, dynamic>.from(raw);
    return Entry(
      sourceId: ref.id,
      kind: MediaKind.novel,
      path: m['path'] ?? '',
      title: (m['name'] ?? '').toString().trim(),
      cover: m['cover'],
      coverHeaders: imageHeaders,
    );
  }

  Future<CatalogPage> _list(String method, List<Object?> args) async {
    final r = await _rt.call(_id, method, args);
    final entries = (r as List? ?? const []).map(_entry).where((e) => e.path.isNotEmpty).toList();
    // LNReader has no hasNextPage: an empty page ends the list.
    return CatalogPage(entries, hasNextPage: entries.isNotEmpty);
  }

  @override
  Future<CatalogPage> popular(int page) => _list('popularNovels', [page, {'showLatestNovels': false}]);

  @override
  Future<CatalogPage> latest(int page) => _list('popularNovels', [page, {'showLatestNovels': true}]);

  @override
  Future<CatalogPage> search(String query, int page) => _list('searchNovels', [query, page]);

  @override
  Future<List<SourceFilter>> filters() async => parseLnFilters(info['filters']);

  // LNReader applies filters to the catalogue only; its search takes a query alone.
  @override
  bool get filtersApplyToSearch => false;

  @override
  Future<CatalogPage> filtered(String query, List<SourceFilter> filters, int page) => query.isNotEmpty
      ? search(query, page)
      : _list('popularNovels', [page, {'showLatestNovels': false, 'filters': lnFiltersJson(filters)}]);

  Unit _unit(dynamic raw) {
    final m = Map<String, dynamic>.from(raw);
    final scan = m['scanlator'];
    return Unit(
      path: m['path'],
      name: (m['name'] ?? '').toString().trim(),
      number: (m['chapterNumber'] as num?)?.toDouble(),
      date: m['releaseTime']?.toString(),
      scanlator: scan is List ? scan.join(', ') : scan?.toString(),
      extra: {if (m['page'] != null) 'page': m['page'].toString()},
    );
  }

  @override
  Future<(Entry, List<Unit>)> details(Entry entry, {void Function(String status)? onProgress}) async {
    final r = Map<String, dynamic>.from(await _rt.call(_id, 'parseNovel', [entry.path]));
    final d = Entry(
      sourceId: ref.id,
      kind: MediaKind.novel,
      path: entry.path,
      title: (r['name'] ?? entry.title).toString().trim(),
      cover: r['cover'] ?? entry.cover,
      author: _clean(r['author']),
      artist: _clean(r['artist']),
      summary: _clean(r['summary']),
      genres: (r['genres'] as String? ?? '')
          .split(RegExp(r'\s*[,;]\s*'))
          .where((g) => g.isNotEmpty)
          .toList(),
      status: EntryStatus.fromLn(r['status']),
      coverHeaders: imageHeaders,
    );
    final units = <Unit>[...(r['chapters'] as List? ?? const []).map(_unit)];
    final totalPages = (r['totalPages'] as num?)?.toInt() ?? 0;
    final canPage = (info['capabilities'] as Map?)?['parsePage'] == true;
    if (canPage && totalPages > 1) {
      final seen = units.map((u) => u.path).toSet();
      for (var p = 1; p <= totalPages; p++) {
        onProgress?.call('Loading chapter list · page $p of $totalPages');
        final page = Map<String, dynamic>.from(await _rt.call(_id, 'parsePage', [entry.path, '$p']));
        for (final u in (page['chapters'] as List? ?? const []).map(_unit)) {
          if (seen.add(u.path)) units.add(u);
        }
      }
    }
    return (d, units);
  }

  String? _clean(dynamic s) {
    final t = s?.toString().trim();
    return (t == null || t.isEmpty) ? null : t;
  }

  @override
  Future<String> chapter(Unit unit) async {
    final r = await _rt.call(_id, 'parseChapter', [unit.path]);
    final html = r?.toString() ?? '';
    if (html.trim().isEmpty) throw InkException('The source returned an empty chapter.');
    return html;
  }

  @override
  String? webUrl(Entry entry) {
    final site = meta.site ?? info['site'] as String?;
    if (entry.path.startsWith('http')) return entry.path;
    if (site == null) return null;
    return Uri.parse(site).resolve(entry.path).toString();
  }

  /// Settings the plugin declares, with current values from its storage.
  Map<String, dynamic> currentSettings() {
    final defs = pluginSettings ?? {};
    final store = _rt.storageOf(_id);
    return defs.map((k, v) {
      final def = Map<String, dynamic>.from(v);
      final stored = store[k];
      if (stored is Map && stored.containsKey('value')) def['value'] = stored['value'];
      return MapEntry(k, def);
    });
  }

  void setSetting(String key, Object? value) => _rt.setStorageValue(_id, key, value);

  String debugDescribe() => jsonEncode(info);
}
