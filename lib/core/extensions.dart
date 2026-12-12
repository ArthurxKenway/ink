import 'dart:async';

import 'package:flutter/foundation.dart';

import '../anime/aniyomi.dart';
import '../ln/ln_plugins.dart';
import '../platform/platform.dart';
import '../sources/source.dart';
import 'models.dart';
import 'store.dart';

enum BridgeState { unsupported, notConfigured, stopped, starting, running, failed }

/// Everything about extensions: repositories, installs, and the sources they provide.
class Extensions extends ChangeNotifier {
  Extensions(this._http, this._store, this._settings, this.ln, this._launcher);

  final InkHttpClient _http;
  final Store _store;
  final Settings _settings;
  final LnPlugins ln;
  final BridgeLauncher _launcher;

  // ------------------------------------------------------------ bridge
  BridgeState bridgeState = BridgeState.stopped;
  String? bridgeMessage;
  BridgeClient? _bridge;
  final List<String> bridgeLog = [];
  List<Map<String, dynamic>> _aniInstalled = [];
  StreamSubscription<String>? _logSub;

  Future<void> init() async {
    await ln.load();
    if (!_launcher.supported) {
      bridgeState = BridgeState.unsupported;
    } else if (_settings.autoStartBridge) {
      unawaited(startBridge(quiet: true));
    }
    notifyListeners();
  }

  Future<({String? java, String? jar})> bridgePaths() async => (
        java: _settings.javaPath ?? await _launcher.findJava(),
        jar: _settings.bridgeJarPath ?? await _launcher.defaultJar(),
      );

  Future<void> startBridge({bool quiet = false}) async {
    if (!_launcher.supported) return;
    final paths = await bridgePaths();
    if (paths.java == null || paths.jar == null) {
      bridgeState = BridgeState.notConfigured;
      bridgeMessage = paths.java == null
          ? 'Java 17 or newer was not found.'
          : 'ink-bridge.jar was not found.';
      notifyListeners();
      return;
    }
    bridgeState = BridgeState.starting;
    bridgeMessage = null;
    notifyListeners();
    _logSub ??= _launcher.logs.listen((l) {
      bridgeLog.add(l);
      if (bridgeLog.length > 400) bridgeLog.removeRange(0, 100);
    });
    try {
      final token = BridgeClient.newToken();
      final dataDir = '${_store.kv.location ?? '.'}${_sep}bridge';
      final uri = await _launcher.start(javaPath: paths.java!, jarPath: paths.jar!, dataDir: dataDir, token: token, dns: _settings.dns, splitTls: _settings.splitTls);
      final client = BridgeClient(_http, uri, token);
      final h = await client.health();
      _bridge = client;
      bridgeState = BridgeState.running;
      bridgeMessage = 'ink-bridge ${h['version'] ?? ''}'.trim();
      await _refreshAniInstalled();
    } catch (e) {
      bridgeState = BridgeState.failed;
      bridgeMessage = e.toString();
    }
    notifyListeners();
  }

  String get _sep => (_store.kv.location ?? '').contains('\\') ? '\\' : '/';

  Future<void> stopBridge() async {
    await _launcher.stop();
    _bridge = null;
    _aniInstalled = [];
    bridgeState = BridgeState.stopped;
    notifyListeners();
  }

  Future<void> _refreshAniInstalled() async {
    final b = _bridge;
    if (b == null) return;
    _aniInstalled = (await b.extensions()).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  // ------------------------------------------------------------ sources

  List<SourceRef> get sources {
    final out = <SourceRef>[
      ...ln.installed.values.map((p) => p.ref),
      for (final ext in _aniInstalled)
        for (final s in (ext['sources'] as List? ?? const []).cast<Map>())
          SourceRef(
            id: 'ani:${s['id']}',
            name: s['name'] ?? ext['name'],
            kind: MediaKind.anime,
            lang: _langLabel(s['lang'] ?? ext['lang'] ?? ''),
            iconUrl: ext['iconUrl'],
            site: s['baseUrl'],
            extensionId: ext['pkg'],
            supportsLatest: s['supportsLatest'] ?? true,
            nsfw: ext['nsfw'] == true,
          ),
    ];
    out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  String _langLabel(String code) => aniyomiLangName(code);

  Future<InkSource> source(String sourceId) async {
    if (sourceId.startsWith('ln:')) return ln.source(sourceId.substring(3));
    if (sourceId.startsWith('ani:')) {
      final b = _bridge;
      if (b == null) {
        throw InkException('Anime sources need ink-bridge running.', hint: 'Start it from Settings → Anime extensions.');
      }
      final ref = sources.firstWhere((s) => s.id == sourceId,
          orElse: () => throw InkException('This anime source is no longer installed.'));
      return AniyomiSource(b, ref, baseUrl: ref.site);
    }
    throw InkException('Unknown source $sourceId');
  }

  SourceRef? refOf(String sourceId) {
    for (final s in sources) {
      if (s.id == sourceId) return s;
    }
    return null;
  }

  // ------------------------------------------------------------ repositories

  final Map<MediaKind, List<ExtensionListing>> _available = {};
  final Map<MediaKind, String?> availableErrors = {};
  final Set<MediaKind> _loadingAvailable = {};

  bool isLoadingAvailable(MediaKind k) => _loadingAvailable.contains(k);
  List<ExtensionListing>? available(MediaKind k) => _available[k];

  Future<void> refreshAvailable(MediaKind kind) async {
    if (_loadingAvailable.contains(kind)) return;
    _loadingAvailable.add(kind);
    availableErrors[kind] = null;
    notifyListeners();
    final repos = kind == MediaKind.novel ? _settings.lnRepos : _settings.aniRepos;
    final all = <String, ExtensionListing>{};
    final errors = <String>[];
    for (final repo in repos) {
      try {
        final items = kind == MediaKind.novel
            ? await ln.fetchRepo(repo)
            : parseAniyomiIndex(repo, (await _http.get(repo)).json());
        for (final i in items) {
          all.putIfAbsent(i.id, () => i);
        }
      } catch (e) {
        errors.add('$repo: $e');
      }
    }
    _available[kind] = all.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    availableErrors[kind] = errors.isEmpty ? null : errors.join('\n');
    _loadingAvailable.remove(kind);
    notifyListeners();
  }

  /// Installed version, or null.
  String? installedVersion(ExtensionListing l) {
    if (l.kind == MediaKind.novel) return ln.installed[l.id]?.version;
    for (final e in _aniInstalled) {
      if (e['pkg'] == l.id) return e['versionName']?.toString() ?? '';
    }
    return null;
  }

  bool hasUpdate(ExtensionListing l) {
    final v = installedVersion(l);
    return v != null && _compareVersions(l.version, v) > 0;
  }

  final Set<String> busy = {};

  Future<void> install(ExtensionListing l) async {
    busy.add(l.id);
    notifyListeners();
    try {
      if (l.kind == MediaKind.novel) {
        await ln.install(l);
      } else {
        final b = _bridge;
        if (b == null) throw InkException('Start ink-bridge to install anime extensions.');
        await b.install(l.id, l.downloadUrl, l.iconUrl);
        await _refreshAniInstalled();
      }
    } finally {
      busy.remove(l.id);
      notifyListeners();
    }
  }

  Future<void> uninstall(MediaKind kind, String id) async {
    busy.add(id);
    notifyListeners();
    try {
      if (kind == MediaKind.novel) {
        await ln.uninstall(id);
      } else {
        await _bridge?.uninstall(id);
        await _refreshAniInstalled();
      }
    } finally {
      busy.remove(id);
      notifyListeners();
    }
  }

  static int _compareVersions(String a, String b) {
    final pa = a.split(RegExp(r'[.\-+]')).map((s) => int.tryParse(s) ?? 0).toList();
    final pb = b.split(RegExp(r'[.\-+]')).map((s) => int.tryParse(s) ?? 0).toList();
    for (var i = 0; i < (pa.length > pb.length ? pa.length : pb.length); i++) {
      final x = i < pa.length ? pa[i] : 0, y = i < pb.length ? pb[i] : 0;
      if (x != y) return x.compareTo(y);
    }
    return 0;
  }
}
