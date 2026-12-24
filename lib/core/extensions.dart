import 'dart:async';

import 'package:flutter/foundation.dart';

import '../anime/aniyomi.dart';
import '../anime/mihon_index.dart';
import '../anime/cloudstream.dart';
import '../ln/ireader.dart';
import '../ln/ln_plugins.dart';
import '../ln/shosetsu.dart';
import '../platform/android_native.dart';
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
  final List<String> bridgeLog = [];

  /// Ids of the add-ons the running bridge loaded (for example `cloudstream`); null until it has started once.
  Set<String>? bridgeAddons;
  List<Map<String, dynamic>> _aniInstalled = [];

  /// Installed Shosetsu extensions, as the bridge lists them.
  List<Map<String, dynamic>> _shoInstalled = [];

  /// Whether the running bridge runs Shosetsu extensions (older ones don't).
  bool _bridgeShosetsu = false;
  StreamSubscription<String>? _logSub;

  /// Where the running bridge listens, or null while it's stopped.
  ({Uri base, String token})? _conn;
  Future<void>? _starting;

  /// The one client everything uses: it starts the bridge when a request needs it.
  late final BridgeClient _bridge = BridgeClient.lazy(_http, _connection);

  /// The bridge is a Java program (a few hundred MB, and CPU to start), so it runs
  /// only while anime sources are in use and stops after this long unused.
  @visibleForTesting
  Duration idleStop = const Duration(minutes: 10);
  DateTime _lastUse = DateTime.now();
  int _inFlight = 0;
  Timer? _idle;

  Future<void> init() async {
    await ln.load();
    // The installed anime extensions from last time, so their sources show without the bridge.
    final cached = await _store.readJson('bridge-extensions');
    if (cached is List) _aniInstalled = [for (final e in cached) if (e is Map) Map<String, dynamic>.from(e)];
    final cachedSho = await _store.readJson('bridge-shosetsu');
    if (cachedSho is List) _shoInstalled = [for (final e in cachedSho) if (e is Map) Map<String, dynamic>.from(e)];
    if (!_launcher.supported) {
      bridgeState = BridgeState.unsupported;
    } else if (_settings.autoStartBridge) {
      unawaited(startBridge(quiet: true));
    }
    notifyListeners();
  }

  Future<({Uri base, String token})> _connection() async {
    _lastUse = DateTime.now();
    if (_conn == null) {
      if (!_launcher.supported) throw InkException('Anime and manga sources, and IReader and Shosetsu novels, need the desktop app.');
      await (_starting ??= startBridge(quiet: true).whenComplete(() => _starting = null));
    }
    final c = _conn;
    if (c == null) {
      throw InkException(bridgeMessage ?? 'ink-bridge didn’t start.', hint: onAndroid ? 'See the log in Settings → Anime extensions.' : 'Check Java and ink-bridge.jar in Settings → Anime extensions.');
    }
    return c;
  }

  /// Runs [f] against the bridge, keeping it from stopping meanwhile.
  Future<T> _use<T>(Future<T> Function(BridgeClient b) f) async {
    _inFlight++;
    try {
      return await f(_bridge);
    } finally {
      _inFlight--;
      _lastUse = DateTime.now();
    }
  }

  @visibleForTesting
  void checkIdle() => _checkIdle();

  void _checkIdle() {
    // On Android it's part of the app, so stopping it frees next to nothing.
    if (onAndroid || _conn == null || _inFlight > 0 || busy.isNotEmpty) return;
    if (DateTime.now().difference(_lastUse) < idleStop) return;
    unawaited(stopBridge(message: 'Stopped while unused. It starts again when you open a source that needs it.'));
  }

  Future<({String? java, String? jar})> bridgePaths() async => (
        java: onAndroid ? '' : _settings.javaPath ?? await _launcher.findJava(),
        jar: onAndroid ? '' : _settings.bridgeJarPath ?? await _launcher.defaultJar(),
      );

  /// Puts an ink-bridge add-on (the separate Cloudstream one) where the bridge loads it from.
  Future<void> installBridgeAddon(Uint8List jar) async {
    await writeFileBytes('$_bridgeData${_sep}addons${_sep}ink-cloudstream.jar', jar);
    await startBridge();
  }

  String get _bridgeData => '${_store.kv.location ?? '.'}${_sep}bridge';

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
    if (bridgeState == BridgeState.running) await stopBridge();
    bridgeState = BridgeState.starting;
    bridgeMessage = null;
    notifyListeners();
    _logSub ??= _launcher.logs.listen((l) {
      bridgeLog.add(l);
      if (bridgeLog.length > 400) bridgeLog.removeRange(0, 100);
    });
    try {
      final token = BridgeClient.newToken();
      final uri = await _launcher.start(javaPath: paths.java!, jarPath: paths.jar!, dataDir: _bridgeData, token: token, dns: _settings.dns, splitTls: _settings.splitTls);
      final h = await BridgeClient(_http, uri, token).health();
      _conn = (base: uri, token: token);
      _lastUse = DateTime.now();
      _idle?.cancel();
      _idle = Timer.periodic(const Duration(minutes: 1), (_) => _checkIdle());
      bridgeState = BridgeState.running;
      bridgeMessage = 'ink-bridge ${h['version'] ?? ''}'.trim();
      _bridgeShosetsu = h['shosetsu'] == true;
      bridgeAddons = {for (final a in (h['addons'] as List? ?? const [])) if (a is Map && a['id'] is String) a['id'] as String};
      await _refreshAniInstalled();
    } catch (e) {
      bridgeState = BridgeState.failed;
      bridgeMessage = e.toString();
    }
    notifyListeners();
  }

  String get _sep => (_store.kv.location ?? '').contains('\\') ? '\\' : '/';

  Future<void> stopBridge({String? message}) async {
    _idle?.cancel();
    _idle = null;
    _conn = null;
    await _launcher.stop();
    bridgeState = BridgeState.stopped;
    bridgeMessage = message;
    notifyListeners();
  }

  Future<void> _refreshAniInstalled() async {
    if (_conn == null) return;
    _aniInstalled = (await _use((b) => b.extensions())).map((e) => Map<String, dynamic>.from(e)).toList();
    _store.writeLater('bridge-extensions', () => _aniInstalled);
    await _refreshShosetsuInstalled();
  }

  Future<void> _refreshShosetsuInstalled() async {
    if (_conn == null || !_bridgeShosetsu) return;
    try {
      _shoInstalled = (await _use((b) => b.shosetsuExtensions())).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (e) {
      // Keep what we knew; the anime and manga sources still work.
      bridgeLog.add('[ink] could not list Shosetsu extensions: $e');
      return;
    }
    _store.writeLater('bridge-shosetsu', () => _shoInstalled);
  }

  // ------------------------------------------------------------ sources

  List<SourceRef> get sources {
    final out = <SourceRef>[
      ...ln.installed.values.map((p) => p.ref),
      ..._shoInstalled.map(shosetsuRef),
      for (final ext in _aniInstalled)
        for (final s in (ext['sources'] as List? ?? const []).cast<Map>())
          SourceRef(
            id: '${switch (s['kind']) { 'manga' => 'manga', 'novel' => 'ireader', _ => 'ani' }}:${s['id']}',
            name: s['name'] ?? ext['name'],
            kind: switch (s['kind']) { 'manga' => MediaKind.manga, 'novel' => MediaKind.novel, _ => MediaKind.anime },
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
      final ref = sources.firstWhere((s) => s.id == sourceId,
          orElse: () => throw InkException('This anime source is no longer installed.'));
      return AniyomiSource(_bridge, ref, baseUrl: ref.site);
    }
    if (sourceId.startsWith('manga:')) {
      final ref = sources.firstWhere((s) => s.id == sourceId,
          orElse: () => throw InkException('This manga source is no longer installed.'));
      return MihonSource(_bridge, ref, baseUrl: ref.site);
    }
    if (sourceId.startsWith('shosetsu:')) {
      final ref = sources.firstWhere((s) => s.id == sourceId,
          orElse: () => throw InkException('This Shosetsu extension is no longer installed.'));
      return ShosetsuSource(_bridge, ref);
    }
    if (sourceId.startsWith('ireader:')) {
      final ref = sources.firstWhere((s) => s.id == sourceId,
          orElse: () => throw InkException('This IReader source is no longer installed.'));
      return IReaderSource(_bridge, ref, baseUrl: ref.site);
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
    final repos = [
      for (final r in _settings.reposFor(kind)) (r, false),
      // IReader repositories list novels too; their extensions run in ink-bridge.
      if (kind == MediaKind.novel)
        for (final r in _settings.ireaderRepos) (r, true),
    ];
    // Shosetsu repositories list novels whose Lua scripts ink-bridge runs.
    final shosetsu = kind == MediaKind.novel ? _settings.shosetsuRepos : const <String>[];
    // Cloudstream repositories list movies, series and anime; the ink-cloudstream add-on runs them.
    final cloudstream = kind == MediaKind.anime ? _settings.cloudstreamRepos : const <String>[];
    final all = <String, ExtensionListing>{};
    final errors = <String>[];
    for (final repo in cloudstream) {
      try {
        for (final i in await fetchCloudstreamRepo(_http, repo)) {
          all.putIfAbsent(i.id, () => i);
        }
      } catch (e) {
        errors.add('$repo: $e');
      }
    }
    for (final repo in shosetsu) {
      try {
        final index = shosetsuIndexUrl(repo);
        final res = await _http.get(index);
        if (!res.ok) throw InkException('Repository returned HTTP ${res.status}', hint: index);
        for (final i in parseShosetsuIndex(index, res.json())) {
          all.putIfAbsent(i.id, () => i);
        }
      } catch (e) {
        errors.add('$repo: $e');
      }
    }
    for (final (repo, ireader) in repos) {
      try {
        final items = ireader
            ? parseIReaderIndex(repo, (await _http.get(repo)).json())
            : kind == MediaKind.novel
                ? await ln.fetchRepo(repo)
                : await fetchExtensionRepo(_http, repo, kind: kind);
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
    if (isShosetsuListing(l)) {
      for (final e in _shoInstalled) {
        if ('shosetsu:${e['id']}' == l.id) return e['version']?.toString() ?? '';
      }
      return null;
    }
    if (l.kind == MediaKind.novel && !isIReaderListing(l)) return ln.installed[l.id]?.version;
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
      if (isShosetsuListing(l)) {
        await _use((b) => b.installShosetsu(shosetsuInstallBody(l)));
        _bridgeShosetsu = true;
        await _refreshShosetsuInstalled();
      } else if (l.kind == MediaKind.novel && !isIReaderListing(l)) {
        await ln.install(l);
      } else {
        await _use((b) => b.install(l.id, l.downloadUrl, l.iconUrl, type: isCloudstreamListing(l) ? kCloudstreamType : null, name: l.name));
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
      final sho = shosetsuId(id);
      if (sho != null) {
        await _use((b) => b.uninstallShosetsu(sho));
        await _refreshShosetsuInstalled();
      } else if (kind == MediaKind.novel && ln.installed.containsKey(id)) {
        await ln.uninstall(id);
      } else {
        await _use((b) => b.uninstall(id));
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
